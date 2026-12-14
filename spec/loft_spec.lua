-- Tests for loft.lua. Run with `busted` from the project root, or
-- `scripts/check.sh` for every Lua version.

-- The tests create many small throwaway classes and poke at their fields
-- without declaring them; annotating each one would bury what is tested.
---@diagnostic disable: inject-field, undefined-field, duplicate-set-field

local LF = require "loft"
local LFClass, LFObject, LFProperty, LFWeakProperty, LFEnum, LFEvent, LFNotificationCenter =
  LF.Class, LF.Object, LF.Property, LF.WeakProperty, LF.Enum, LF.Event, LF.NotificationCenter

local function collect()
  collectgarbage("collect")
  collectgarbage("collect")
end

--- Runs `f` and returns the error message, or fails if `f` succeeds.
---@param f function
---@return string
local function errorOf(f)
  local ok, err = pcall(f)
  if ok then error("expected an error", 2) end
  return tostring(err)
end

describe("LF.is*", function()
  it("recognize their own kinds", function()
    local Cls = LFClass(LFObject)
    assert.is_true(LF.isClass(Cls))
    assert.is_true(LF.isClass(LFObject))
    assert.is_true(LF.isObject(Cls()))
    assert.is_false(LF.isObject(Cls))
    assert.is_false(LF.isClass(Cls()))
    assert.is_true(LF.isProperty(LFProperty()))
    assert.is_true(LF.isEnum(LFEnum("A")))
    assert.is_true(LF.isEvent(LFEvent()))
    assert.is_true(LF.isNotificationCenter(LFNotificationCenter()))
    assert.is_true(LF.isEmptyTable({}))
    assert.is_false(LF.isEmptyTable({ 1 }))
  end)

  it("accept any value", function()
    for _, v in ipairs{ {}, 42, "string", true, function() end } do
      assert.is_false(LF.isClass(v))
      assert.is_false(LF.isObject(v))
      assert.is_false(LF.isProperty(v))
      assert.is_false(LF.isEnum(v))
      assert.is_false(LF.isEvent(v))
      assert.is_false(LF.isNotificationCenter(v))
    end
    assert.is_false(LF.isClass(nil))
    assert.is_false(LF.isObject(nil))
  end)
end)

describe("Classes", function()
  local Class1, Class2

  before_each(function()
    Class1 = LFClass(LFObject)
    Class1.v = LFProperty()

    function Class1:methodA()
      return self.v + 100
    end

    Class2 = LFClass(Class1, {
      event1 = LFEvent(),
      v = LFProperty()
    })

    function Class2:init(x)
      self.v = x
    end

    function Class2.v:get()
      return self._v + 1
    end
  end)

  it("know their superclass", function()
    assert.equal(LFObject, Class1.__super)
    assert.equal(LFObject, Class1:superclass())
    assert.equal(Class1, Class2:superclass())
    assert.is_nil(LFObject:superclass())
  end)

  it("answer subclass and kind queries", function()
    assert.is_true(Class2:subclassOf(Class1))
    assert.is_false(Class1:subclassOf(Class2))
    assert.is_false(Class1:subclassOf(Class1))
    assert.is_true(Class1:hasSubclass(Class2))
    assert.is_false(Class2:hasSubclass(Class1))
    assert.is_true(Class1:kindOf(Class1))
    assert.is_true(Class2:kindOf(Class1))
  end)

  it("create instances and call init", function()
    local o1 = Class1()
    local o2 = Class2(4)

    assert.is_true(o1:instanceOf(Class1))
    assert.is_false(o1:instanceOf(Class2))
    assert.is_false(o2:instanceOf(Class1))
    assert.is_true(o2:kindOf(Class1))
    assert.equal(Class2, getmetatable(o2))
    assert.is_nil(o1.v)
    assert.equal(5, o2.v)
    assert.equal(105, o2:methodA())
  end)

  it("reject class methods on instances", function()
    assert.matches("class method", errorOf(function() Class1():superclass() end), 1, true)
  end)

  it("require a superclass", function()
    ---@diagnostic disable-next-line: param-type-mismatch
    assert.matches("superclass", errorOf(function() LFClass(nil) end), 1, true)
    assert.matches("superclass", errorOf(function() LFClass({}) end), 1, true)
  end)

  it("do not expose class internals on instances", function()
    local a = Class1()
    assert.is_nil(a.__super)
    assert.is_nil(a.__index)
    assert.is_nil(a.__newindex)
    assert.is_nil(a.__isObject)
  end)

  describe("calling the superclass", function()
    it("works through Cls:superclass()", function()
      local X = LFClass(LFObject)
      function X:init() X:superclass().init(self); self.trail = "X" end
      local Y = LFClass(X)
      function Y:init() Y:superclass().init(self); self.trail = self.trail .. "Y" end
      local Z = LFClass(Y)
      function Z:init() Z:superclass().init(self); self.trail = self.trail .. "Z" end
      assert.equal("XYZ", Z().trail)
    end)

    it("fails right away through self.__super", function()
      local W = LFClass(LFClass(LFClass(LFObject)))
      function W:init() self.__super.init(self) end
      assert.has_error(function() W() end)
    end)
  end)

  describe("inheritance", function()
    local A, B, C

    before_each(function()
      A = LFClass(LFObject)
      function A:m() return "A1" end
      B = LFClass(A)
      C = LFClass(B)
    end)

    it("passes changes to subclasses created earlier", function()
      local c = C()
      assert.equal("A1", c:m())
      function A:m() return "A2" end
      assert.equal("A2", c:m())
    end)

    it("keeps a subclass's own definition", function()
      local c = C()
      function B:m() return "B" end
      function A:m() return "A3" end
      assert.equal("B", c:m())
    end)

    it("shows the inherited definition again when the own one is removed", function()
      local c = C()
      function B:m() return "B" end
      B.m = nil
      assert.equal("A1", c:m())
      A.m = nil
      assert.is_nil(c.m)
    end)
  end)

  describe("metamethods", function()
    it("are inherited, also by subclasses created earlier", function()
      local A = LFClass(LFObject)
      local B = LFClass(A)
      function A:__tostring() return "A:" .. tostring(self.name) end
      local C = LFClass(B)
      local b, c = B(), C()
      b.name, c.name = "b", "c"
      assert.equal("A:b", tostring(b))
      assert.equal("A:c", tostring(c))
    end)

    it("can be overridden", function()
      local A = LFClass(LFObject)
      function A:__tostring() return "A" end
      local B = LFClass(A)
      local C = LFClass(B)
      function B:__tostring() return "B" end
      assert.equal("A", tostring(A()))
      assert.equal("B", tostring(B()))
      assert.equal("B", tostring(C()))
    end)

    it("include comparison and call", function()
      local A = LFClass(LFObject)
      function A:__eq(other) return self.name == other.name end
      function A:__call(x) return x * 2 end
      local C = LFClass(LFClass(A))
      local c1, c2 = C(), C()
      c1.name, c2.name = "c", "c"
      assert.is_true(c1 == c2)
      assert.equal(6, c1(3))
    end)

    it("are removed from subclasses when removed from the class", function()
      local A = LFClass(LFObject)
      function A:__tostring() return "A" end
      local c = LFClass(A)()
      assert.equal("A", tostring(c))
      A.__tostring = nil
      assert.are_not.equal("A", tostring(c))
    end)
  end)

  describe("mixins", function()
    it("copy a table into the class", function()
      local Cls = LFClass(LFObject, { greet = function() return "hi" end }, { v = LFProperty() })
      assert.equal("hi", Cls().greet())
      assert.is_true(LF.isProperty(Cls.v))
      assert.equal("_v", Cls.v.ivar)
    end)

    it("copy a class without replacing the superclass", function()
      local M = LFClass(LFObject, { p = LFProperty() })
      function M:hello() return "hello" end
      function M:__tostring() return "M" end
      local N = LFClass(LFObject, M)
      assert.equal(LFObject, N:superclass())
      assert.equal("hello", N():hello())
      assert.equal("M", tostring(N()))
    end)

    it("copy properties, so the class can change them alone", function()
      local M = LFClass(LFObject, { p = LFProperty() })
      local N = LFClass(LFObject, M)
      assert.are_not.equal(M.p, N.p)
      function N.p:get() return "N" end
      assert.equal("N", N().p)
      assert.is_nil(M().p)
    end)

    it("ignore __super in a table", function()
      local Other = LFClass(LFObject)
      local Cls = LFClass(LFObject, { __super = Other })
      assert.equal(LFObject, Cls:superclass())
      assert.is_nil(Cls().__super)
    end)

    it("copy only what a class defines itself", function()
      local Base = LFClass(LFObject)
      function Base:fromBase() end
      local M = LFClass(Base)
      function M:fromM() end
      local N = LFClass(LFObject, M)
      assert.is_function(N.fromM)
      assert.is_nil(N.fromBase)
    end)

    it("assign fields on an instance", function()
      local Cls = LFClass(LFObject, { v = LFProperty() })
      local obj = Cls()
      obj:mixin({ v = 1, w = 2 })
      assert.equal(1, rawget(obj, "_v"))
      assert.equal(2, obj.w)
    end)
  end)
end)

describe("Properties", function()
  it("store their value in an instance variable", function()
    local Cls = LFClass(LFObject)
    Cls.v = LFProperty()
    local obj = Cls()
    obj.v = 3
    assert.equal(3, obj.v)
    assert.equal(3, rawget(obj, "_v"))
    assert.is_nil(rawget(obj, "v"))
  end)

  it("accept a custom instance variable and accessors", function()
    local Cls = LFClass(LFObject)
    Cls.a = LFProperty("storage")
    Cls.b = LFProperty{
      get = function(self, ivar) return (rawget(self, ivar) or 0) * 10 end,
      set = function(self, value, ivar) rawset(self, ivar, value + 1) end
    }
    local obj = Cls()
    obj.a, obj.b = "x", 1
    assert.equal("x", rawget(obj, "storage"))
    assert.equal(2, rawget(obj, "_b"))
    assert.equal(20, obj.b)
  end)

  it("cannot use their own name as instance variable", function()
    local Cls = LFClass(LFObject)
    assert.matches("own name", errorOf(function() Cls.v = LFProperty("v") end), 1, true)
  end)

  it("can have one accessor overridden in a subclass without changing the parent", function()
    local P = LFClass(LFObject)
    P.v = LFProperty()
    function P.v:set(value, ivar) rawset(self, ivar, value * 2) end
    local C = LFClass(P)
    function C.v:get(ivar) return "child:" .. tostring(rawget(self, ivar)) end

    local p, c = P(), C()
    p.v, c.v = 1, 1
    assert.equal(2, p.v)
    assert.equal("child:2", c.v)
    assert.are_not.equal(P.v, C.v)
    assert.equal("_v", C.v.ivar)
  end)

  it("reach subclasses when declared or redeclared on the parent later", function()
    local A = LFClass(LFObject)
    local C = LFClass(LFClass(A))
    local c = C()

    A.p = LFProperty()
    c.p = 3
    assert.equal(3, c.p)
    assert.equal(3, rawget(c, "_p"))

    function C.p:get(ivar) return "C" .. tostring(rawget(self, ivar)) end
    A.p = LFProperty{ set = function(self, value, ivar) rawset(self, ivar, value + 1) end }
    c.p = 1
    assert.equal("C2", c.p)

    local a = A()
    a.p = 1
    assert.equal(2, a.p)
  end)

  describe("weak", function()
    it("let go of their value", function()
      local Node = LFClass(LFObject, { parent = LFWeakProperty() })
      local child = Node()
      local parent = Node() ---@type LFObject?
      child.parent = parent
      assert.equal(parent, child.parent)
      parent = nil -- luacheck: ignore 311 (dropping the only reference)
      collect()
      assert.is_nil(child.parent)
    end)
  end)
end)

describe("Observers", function()
  local Model

  before_each(function()
    Model = LFClass(LFObject, { v = LFProperty() })
  end)

  it("are called with sender, key, new and old value", function()
    local obj, log = Model(), {}
    obj:addObserver("v", function(sender, key, new, old)
      log[#log + 1] = { sender, key, new, old }
    end)
    obj.v = 1
    obj.v = 2
    assert.same({ { obj, "v", 1, nil }, { obj, "v", 2, 1 } }, log)
  end)

  it("call an action on a target, by function or method name", function()
    local Target = LFClass(LFObject)
    function Target:changed(sender, key) self.seen = { sender, key } end
    local obj, t1, t2 = Model(), Target(), Target()
    obj:addObserver("v", t1, t1.changed)
    obj:addObserver("v", t2, "changed")
    obj.v = 4
    assert.same({ obj, "v" }, t1.seen)
    assert.same({ obj, "v" }, t2.seen)
  end)

  it("are not called when the value does not change", function()
    local obj, n = Model(), 0
    obj:addObserver("v", function() n = n + 1 end)
    obj.v = 1
    obj.v = 1
    obj.v = 2
    assert.equal(2, n)
  end)

  it("keep notifying with a custom instance variable", function()
    local Cls = LFClass(LFObject, { w = LFProperty("storage") })
    local obj, n = Cls(), 0
    obj:addObserver("w", function() n = n + 1 end)
    obj.w = 1
    obj.w = 2
    obj.w = 3
    assert.equal(3, n)
  end)

  it("can be notified by hand", function()
    local obj, log = Model(), {}
    obj:addObserver("v", function(_, _, new, old) log[#log + 1] = { new, old } end)
    rawset(obj, "_v", 5)
    obj:notifyPropertyChange("v")
    obj:notifyPropertyChange("v", 6, 5)
    assert.same({ { 5, nil }, { 6, 5 } }, log)
  end)

  it("are skipped when automatic notifications are off", function()
    local Quiet = LFClass(Model)
    function Quiet:automaticallyNotifiesObserversFor(key) return key ~= "v" end
    local obj, n = Quiet(), 0
    obj:addObserver("v", function() n = n + 1 end)
    obj.v = 1
    assert.equal(0, n)
  end)

  it("can be removed from one key or from all keys", function()
    local Cls = LFClass(LFObject, { a = LFProperty(), b = LFProperty() })
    local Target = LFClass(LFObject)
    function Target:changed() self.n = (self.n or 0) + 1 end
    local obj, t = Cls(), Target()
    obj:addObserver("a", t, "changed")
    obj:addObserver("b", t, "changed")

    obj:removeObserver("a", t, "changed")
    obj.a, obj.b = 1, 1
    assert.equal(1, t.n)

    obj:removeObserver(t)
    obj.a, obj.b = 2, 2
    assert.equal(1, t.n)
    assert.is_nil(rawget(obj, "__observers"))
  end)

  it("hold their targets weakly", function()
    local Target = LFClass(LFObject)
    function Target:changed() end
    local obj = Model()
    obj:addObserver("v", Target(), "changed")
    collect()
    obj.v = 1
    assert.is_false(rawget(obj, "__observers").v:hasConnections())
  end)
end)

describe("Events", function()
  it("call function handlers and target actions", function()
    local ev, log = LFEvent(), {}
    local Target = LFClass(LFObject)
    function Target:onEvent(x) log[#log + 1] = "method " .. x end
    local t = Target()
    ev:connect(function(x) log[#log + 1] = "function " .. x end)
    ev:connect(t, "onEvent")
    ev:connect(t, function(_, x) log[#log + 1] = "action " .. x end)
    ev(1)
    table.sort(log)
    assert.same({ "action 1", "function 1", "method 1" }, log)
  end)

  it("become a separate event on each instance", function()
    local Cls = LFClass(LFObject, { changed = LFEvent() })
    local a, b = Cls(), Cls()
    assert.is_true(LF.isEvent(a.changed))
    assert.are_not.equal(a.changed, b.changed)
    assert.equal(a.changed, a.changed)

    local sender
    a.changed:connect(function(s) sender = s end)
    a:changed()
    assert.equal(a, sender)
  end)

  it("require an action for target handlers", function()
    assert.has_error(function() LFEvent():connect({}) end)
  end)

  it("disconnect functions, one action or all actions of a target", function()
    local ev, n = LFEvent(), 0
    local f = function() n = n + 1 end
    local t = {}
    local action = function() n = n + 10 end
    ev:connect(f)
    ev:connect(t, action)
    ev:connect(t, function() n = n + 100 end)
    ev()
    assert.equal(111, n)

    ev:disconnect(f)
    ev:disconnect(t, action)
    ev()
    assert.equal(211, n)

    ev:disconnect(t)
    ev()
    assert.equal(211, n)
    assert.is_false(ev:hasConnections())
  end)

  it("hold their targets weakly", function()
    local ev = LFEvent()
    ev:connect({}, function() end)
    collect()
    assert.is_false(ev:hasConnections())
  end)

  describe("dispatch", function()
    it("still calls the next handler when one disconnects itself", function()
      local ev, calls = LFEvent(), {}
      local f1
      f1 = function() calls[#calls + 1] = 1; ev:disconnect(f1) end
      ev:connect(f1)
      ev:connect(function() calls[#calls + 1] = 2 end)
      ev()
      ev()
      assert.same({ 1, 2, 2 }, calls)
    end)

    it("skips a handler disconnected earlier in the same dispatch", function()
      local ev, hits = LFEvent(), 0
      local victim = function() hits = hits + 1 end
      ev:connect(function() ev:disconnect(victim) end)
      ev:connect(victim)
      ev()
      assert.equal(0, hits)
    end)

    it("calls a handler connected during dispatch from the next dispatch on", function()
      local ev, late = LFEvent(), 0
      ev:connect(function() ev:connect(function() late = late + 1 end) end)
      ev()
      assert.equal(0, late)
      ev()
      assert.equal(1, late)
    end)
  end)
end)

describe("Notification center", function()
  it("dispatches by key", function()
    local nc, seen = LFNotificationCenter(), {}
    nc:addObserverForKey("ping", function(x) seen.ping = x end)
    nc:addObserverForKey("pong", function(x) seen.pong = x end)
    nc:postNotification("ping", 7)
    assert.same({ ping = 7 }, seen)
    nc:postNotification("nobody", 1)
  end)

  it("removes observers by key or from every key", function()
    local nc, n = LFNotificationCenter(), 0
    local f = function() n = n + 1 end
    nc:addObserverForKey("a", f)
    nc:addObserverForKey("b", f)
    nc:removeObserverForKey("a", f)
    nc:postNotification("a")
    nc:postNotification("b")
    assert.equal(1, n)
    nc:removeObserver(f)
    assert.is_false(nc:hasObservers())
  end)

  it("holds target observers weakly", function()
    local nc, seen = LFNotificationCenter(), nil
    nc:addObserverForKey("ping", function(x) seen = x end)
    nc:addObserverForKey("ping", {}, function() error("collected target was called") end)
    collect()
    nc:postNotification("ping", 8)
    assert.equal(8, seen)
  end)
end)

describe("Enums", function()
  it("number names from 1", function()
    local E = LFEnum("First", "Second")
    assert.is_true(E:isMember(E.First))
    assert.equal(E.Second, E[2])
    assert.equal(2, E.Second.ordinal)
    assert.equal("Second", E.Second.name)
  end)

  it("take explicit ordinals", function()
    local E = LFEnum{ A = 1, B = 5 }
    assert.equal(E.B, E[5])
    assert.equal(5, E.B.ordinal)
  end)

  it("tell their own members apart", function()
    local E1, E2 = LFEnum("A"), LFEnum("A")
    assert.is_false(E1:isMember(E2.A))
    assert.is_false(E1:isMember({}))
    assert.is_false(E1:isMember(5))
  end)

  it("reject member names that clash with methods", function()
    assert.matches("reserved", errorOf(function() LFEnum("isMember", "Other") end), 1, true)
  end)
end)

describe("Module", function()
  it("does not set globals by default", function()
    assert.is_nil(rawget(_G, "LFClass"))
  end)

  it("exports globals on request", function()
    local env = {}
    assert.equal(LF, LF.exportGlobals(env))
    assert.equal(LFClass, env.LFClass)
    assert.equal(LFObject, env.LFObject)
    assert.equal(LF, env.LF)
  end)
end)
