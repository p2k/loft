
--[[
  LOFT: Lua Object Foundation Toolkit
  Copyright (C) 2026 Patrick "p2k" Schneider

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
]]--

--- A small class system for Lua 5.2 and later, loosely modelled on
--- NeXTSTEP's Foundation: classes with single inheritance and mixins,
--- properties with optional accessors, key-value observing, events, a
--- notification center and enums.
---
--- ```lua
--- local LF = require "loft"
---
--- ---@class Point : LFObject
--- ---@field x number
--- ---@field y number
--- ---@operator call: Point
--- local Point = LF.Class(LF.Object, { x = LF.Property(), y = LF.Property() })
---
--- ---@param x number
--- ---@param y number
--- function Point:init(x, y)
---   self.x, self.y = x, y
--- end
--- ```
---
--- Annotate a class's constructor with `---@operator call: Point`, not with
--- `---@overload`: the language server stops treating a class with an
--- overload as a table, so it could no longer be passed as a superclass.

--------------------------------------------------------------------------------
-- Type declarations
--------------------------------------------------------------------------------

--- What a handler connected to an object target calls: a function that
--- receives the target followed by the event's arguments, or the name of a
--- method of the target.
---@alias LFAction string|fun(target: any, ...: any)

--- Getter of a property. Receives the instance and the name of the property's
--- instance variable.
---@alias LFGetter fun(self: LFObject, ivar: string): any

--- Setter of a property. Receives the instance, the new value and the name of
--- the property's instance variable.
---@alias LFSetter fun(self: LFObject, value: any, ivar: string)

--- Named arguments for `LFProperty{...}`.
---@class LFPropertyArgs
---@field ivar? string Instance variable that stores the value. Defaults to `"_" .. key`.
---@field get? LFGetter
---@field set? LFSetter

--- Bookkeeping for one class. It is also the metatable of the class table.
---@class LFClassMeta
---@field package lookup table Everything the class defines or inherits.
---@field package own table<any, true> Keys the class defines itself.
---@field package subclasses table<LFObject, true> Direct subclasses (weak keys).
---@field package instanceMeta table Metatable of the class's instances.

--- One connection of an event.
---@class LFEventEntry
---@field package fn? fun(...: any) Handler function, for function handlers.
---@field package action? LFAction Action, for handlers on a target object.
---@field package removed? boolean Set when the handler is disconnected.

-- Predeclarations

--- The module table returned by `require "loft"`.
---@class LF
local LF = {}

--- Creates classes: `LFClass(super, mixin, ...)`.
---@class LFClass
---@overload fun(super: LFObject, ...: table|LFObject): LFObject
local LFClass = {}

--- Root class of every class. Classes and their instances share this type:
--- annotate your own classes with `---@class MyClass : LFObject`.
---
--- Calling a class creates an instance and passes the arguments to `init`.
---@class LFObject
---@field __super LFObject? The superclass. Only set on classes, never visible on instances.
---@field package __observers table<string, LFEvent>? Observers by key, on instances.
---@operator call: LFObject
local LFObject = {}

--- Declares a property on a class. Reading or assigning the property on an
--- instance goes through its getter and setter, or reads and writes the
--- instance variable `ivar` directly when they are not set. Unless given,
--- `ivar` is set to `"_" .. key` when the property is assigned to a class.
---@class LFProperty
---@field ivar string? Instance variable that stores the value.
---@field get LFGetter? Getter; `nil` reads the instance variable.
---@field set LFSetter? Setter; `nil` writes the instance variable.
---@overload fun(ivar?: string, getter?: LFGetter, setter?: LFSetter): LFProperty
---@overload fun(args: LFPropertyArgs): LFProperty
local LFProperty = {}

--- Declares a property that holds its value weakly: once nothing else
--- references the value, the property reads as `nil`.
---@class LFWeakProperty
---@overload fun(ivar?: string): LFProperty
local LFWeakProperty = {}

--- An enumeration. Members are reachable by name and by ordinal.
---@class LFEnum
---@field [string|integer] LFEnumMember
---@overload fun(...: string): LFEnum
---@overload fun(members: table<string, integer>): LFEnum
local LFEnum = {}

--- A member of an `LFEnum`.
---@class LFEnumMember
---@field name string
---@field ordinal integer

--- An event: a list of handlers that calling the event invokes with the
--- event's arguments.
---
--- Function handlers are called first, in connection order, then handlers on
--- target objects (in no particular order). Targets are held weakly. Handlers
--- may connect or disconnect while the event is dispatching: the dispatch works
--- on a snapshot, new handlers are called from the next dispatch on, and a
--- handler that is disconnected before its turn is skipped.
---
--- Declared on a class, an event becomes a separate event on each instance.
---@class LFEvent
---@field package sfuns LFEventEntry[] Function handlers, in connection order.
---@field package sobjs table<any, LFEventEntry[]> Handlers by target (weak keys).
---@overload fun(): LFEvent
---@overload fun(...: any)
local LFEvent = {}

--- Dispatches events by key: a dictionary of `LFEvent`s.
---@class LFNotificationCenter
---@field package observers table<any, LFEvent>
---@overload fun(): LFNotificationCenter
local LFNotificationCenter = {}

--------------------------------------------------------------------------------
-- How classes work
--
-- Each class has three tables:
--   * the class table, which holds nothing but __super, so that every
--     assignment to it reaches __setClassProperty;
--   * its lookup table, with everything the class defines or inherits; it is
--     the __index of the class table;
--   * the metatable of its instances, which carries the metamethods. Its
--     __metatable field is the class, so getmetatable(instance) still returns
--     the class.
-- __setClassProperty pushes every change down into the lookup tables and
-- instance metatables of all subclasses, so a lookup is one table access.
--------------------------------------------------------------------------------

--- Bookkeeping of every class, by class table.
---@type table<LFObject, LFClassMeta>
local CLASS_META = setmetatable({}, { __mode = "k" })

--- Metatable shared by the members of each enum, by enum.
---@type table<LFEnum, table>
local ENUM_MEMBER_META = setmetatable({}, { __mode = "k" })

--- Metamethods that instances get from their class and its superclasses.
--- Names a Lua version does not know are copied too, and simply never used.
---@type table<string, true>
local METAMETHODS = {}
for _, name in ipairs{
  "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__idiv",
  "__band", "__bor", "__bxor", "__shl", "__shr", "__bnot", "__concat",
  "__len", "__eq", "__lt", "__le", "__call", "__tostring", "__close",
  "__gc", "__pairs"
} do
  METAMETHODS[name] = true
end

--- Metatables of property objects: `LFProperty`, and one per property that
--- other properties were derived from.
---@type table<table, true>
local PROPERTY_META = setmetatable({ [LFProperty] = true }, { __mode = "k" })

--- The metatable of the properties derived from a property, by property.
---@type table<LFProperty, table>
local DERIVED_META = setmetatable({}, { __mode = "k" })

--------------------------------------------------------------------------------
-- LF: Common functions
--------------------------------------------------------------------------------

--- Returns the metatable of a table, or `nil` for any other value.
---@param obj any
---@return table?
local function metatableOf(obj)
  if type(obj) ~= "table" then return nil end
  return getmetatable(obj)
end

---@param obj any
---@return boolean
local function isProperty(obj)
  return PROPERTY_META[metatableOf(obj)] == true
end

--- Tells whether a value is a class created by `LFClass` (or `LFObject`).
---@param obj any
---@return boolean
function LF.isClass(obj)
  return obj ~= nil and CLASS_META[obj] ~= nil
end

--- Tells whether a value is an instance of a class.
---@param obj any
---@return boolean
function LF.isObject(obj)
  local mt = metatableOf(obj)
  return mt ~= nil and CLASS_META[mt] ~= nil
end

--- Tells whether a value is a property declaration (`LFProperty`).
---@type fun(obj: any): boolean
LF.isProperty = isProperty

--- Tells whether a value is an enum created by `LFEnum`.
---@param obj any
---@return boolean
function LF.isEnum(obj)
  return metatableOf(obj) == LFEnum
end

--- Tells whether a value is an event created by `LFEvent`.
---@param obj any
---@return boolean
function LF.isEvent(obj)
  return metatableOf(obj) == LFEvent
end

--- Tells whether a value is a notification center.
---@param obj any
---@return boolean
function LF.isNotificationCenter(obj)
  return metatableOf(obj) == LFNotificationCenter
end

--- Tells whether a table has no entries.
---@param obj table
---@return boolean
function LF.isEmptyTable(obj)
  return next(obj, nil) == nil
end

--------------------------------------------------------------------------------
-- Property helpers (used by the class machinery below)
--
-- A subclass never shares a property object with its superclass. It gets a
-- derived property instead, which falls back to its parent for every field it
-- does not set itself. That way a subclass can override only the getter or
-- only the setter, and later changes to the parent still reach it.
--------------------------------------------------------------------------------

--- Returns the metatable for properties derived from `prop`.
---@param prop LFProperty
---@return table
local function derivedMetaFor(prop)
  local mt = DERIVED_META[prop]
  if mt == nil then
    mt = { __index = prop }
    DERIVED_META[prop] = mt
    PROPERTY_META[mt] = true
  end
  return mt
end

--- Creates a property that falls back to `prop` for every field.
---@param prop LFProperty
---@return LFProperty
local function deriveProperty(prop)
  return setmetatable({}, derivedMetaFor(prop))
end

--- Tells whether `prop` is a derived property that sets a field of its own,
--- e.g. because a subclass overrode its getter.
---@param prop any
---@return boolean
local function isCustomized(prop)
  return isProperty(prop) and getmetatable(prop) ~= LFProperty and (
    rawget(prop, "get") ~= nil or rawget(prop, "set") ~= nil or rawget(prop, "ivar") ~= nil)
end

---@param obj LFObject
---@param prop LFProperty
---@return any
local function getPropertyValue(obj, prop)
  local get = prop.get
  if get ~= nil then
    return get(obj, prop.ivar)
  else
    return rawget(obj, prop.ivar)
  end
end

---@param obj LFObject
---@param prop LFProperty
---@param value any
local function setPropertyValue(obj, prop, value)
  local set = prop.set
  if set ~= nil then
    set(obj, value, prop.ivar)
  else
    rawset(obj, prop.ivar, value)
  end
end

--------------------------------------------------------------------------------
-- Instance metatables
--------------------------------------------------------------------------------

--- Creates the metatable for the instances of `cls`.
---@param cls LFObject
---@param lookup table The lookup table of `cls`.
---@return table
local function makeInstanceMeta(cls, lookup)
  local imeta = { __metatable = cls }

  -- Reads go to the class: properties call their getter, and an event
  -- declared on the class is replaced by a fresh event for this instance.
  function imeta.__index(obj, key)
    local value = lookup[key]
    local value_mt = getmetatable(value)

    if PROPERTY_META[value_mt] then
      return getPropertyValue(obj, value)
    elseif value_mt == LFEvent then
      value = LFEvent()
      rawset(obj, key, value)
    end

    return value
  end

  -- Writes to a property call its setter and notify observers; everything
  -- else is stored in the instance.
  function imeta.__newindex(obj, key, value)
    local prop = lookup[key]

    if not isProperty(prop) then
      rawset(obj, key, value)
      return
    end

    -- Only pay for change detection when someone is listening.
    local event
    local observers = rawget(obj, "__observers")
    if observers ~= nil then
      event = observers[key]
      if event ~= nil and not obj:automaticallyNotifiesObserversFor(key) then
        event = nil
      end
    end

    if event == nil then
      setPropertyValue(obj, prop, value)
      return
    end

    local old = getPropertyValue(obj, prop)
    setPropertyValue(obj, prop, value)
    local new = getPropertyValue(obj, prop)

    if not rawequal(old, new) then
      event(obj, key, new, old)
    end
  end

  return imeta
end

--------------------------------------------------------------------------------
-- LFClass: Class creation and core functions
--------------------------------------------------------------------------------

--- Raises an error unless `self` is a class. Call it first thing in methods
--- that only make sense on classes.
---@param self any
function LFClass.assertClassmethod(self)
  if not LF.isClass(self) then error("Attempted to call a class method on an instance!", 3) end
end

--- Creates an instance of the class `self` and calls its `init` with the
--- given arguments. This is the `__call` of every class.
---@package
---@param self LFObject The class.
---@param ... any Arguments for `init`.
---@return LFObject
function LFClass:__newInstance(...)
  local obj = setmetatable({}, CLASS_META[self].instanceMeta)

  obj:init(...)

  return obj
end

--- Stores `value` under `key` in the lookup table and, for metamethods, in
--- the instance metatable.
---@param meta LFClassMeta
---@param key any
---@param value any
local function updateLookup(meta, key, value)
  meta.lookup[key] = value
  if METAMETHODS[key] then
    meta.instanceMeta[key] = value
  end
end

--- Gives `cls` the value `value` its superclass now has for `key`, unless
--- `cls` defines `key` itself, and passes it on to the subclasses of `cls`.
---@param cls LFObject
---@param key any
---@param value any
local function inherit(cls, key, value)
  local meta = CLASS_META[cls]
  if meta.own[key] then return end

  if isProperty(value) then
    local current = meta.lookup[key]
    if isCustomized(current) then
      setmetatable(current, derivedMetaFor(value))
      value = current
    else
      value = deriveProperty(value)
    end
  end
  updateLookup(meta, key, value)

  for sub in pairs(meta.subclasses) do
    inherit(sub, key, value)
  end
end

--- Defines `key` on the class `self`, or removes the class's own definition
--- when `value` is `nil` (the inherited one, if any, shows again). This is the
--- `__newindex` of every class.
---
--- A property gets the instance variable `"_" .. key` unless it names one; it
--- may not name `key` itself.
---@package
---@param self LFObject The class.
---@param key any
---@param value any
function LFClass:__setClassProperty(key, value)
  local meta = CLASS_META[self]

  if value == nil then
    meta.own[key] = nil
    local super = rawget(self, "__super")
    inherit(self, key, super and CLASS_META[super].lookup[key])
    return
  end

  if isProperty(value) then
    if value.ivar == nil then
      value.ivar = "_" .. key
    end
    if value.ivar == key then
      error("Property '" .. tostring(key) .. "' cannot use its own name as instance variable!", 2)
    end
  end

  meta.own[key] = true
  updateLookup(meta, key, value)

  for sub in pairs(meta.subclasses) do
    inherit(sub, key, value)
  end
end

--- Turns the table `cls` into an empty class.
---@param cls table
---@return LFObject
local function makeClass(cls)
  local lookup = {}
  ---@type LFClassMeta
  local meta = {
    __call = LFClass.__newInstance,
    __index = lookup,
    __newindex = LFClass.__setClassProperty,
    lookup = lookup,
    own = {},
    subclasses = setmetatable({}, { __mode = "k" }),
    instanceMeta = makeInstanceMeta(cls, lookup)
  }
  CLASS_META[cls] = meta
  return setmetatable(cls, meta)
end

--- Creates a subclass of `super` and copies each mixin into it, in order.
--- This is the `__call` of `LFClass`.
---@package
---@param super LFObject The superclass, `LFObject` or one of its subclasses.
---@param ... table|LFObject Mixins: tables or classes (see `LFObject:mixin`).
---@return LFObject
function LFClass:__createClass(super, ...)
  if not LF.isClass(super) then error("Cannot create a class without superclass!", 2) end

  local cls = makeClass({ __super = super })
  local meta, superMeta = CLASS_META[cls], CLASS_META[super]

  for key, value in pairs(superMeta.lookup) do
    if isProperty(value) then value = deriveProperty(value) end
    updateLookup(meta, key, value)
  end
  superMeta.subclasses[cls] = true

  for _, mixin in ipairs{...} do
    cls:mixin(mixin)
  end

  return cls
end

setmetatable(LFClass --[[@as table]], { __call = LFClass.__createClass })

--------------------------------------------------------------------------------
-- LFObject: Base class for all objects
--------------------------------------------------------------------------------

--- Initializes a new instance. Called with the arguments given to the class
--- when creating an instance. Does nothing by default; to run the
--- superclass's `init` from an override, name the class:
--- `MyClass:superclass().init(self, ...)`.
---@param ... any
function LFObject:init(...) -- luacheck: no unused args
end

--- Copies the entries of `mixin` into `self`.
---
--- On a class, every entry is defined on the class (properties are copied, so
--- the class can change them without affecting `mixin`). On an instance, the
--- entries are assigned like ordinary fields, so properties go through their
--- setters. When `mixin` is a class, only what it defines itself is copied,
--- not what it inherits.
---@param mixin table|LFObject
function LFObject:mixin(mixin)
  local isClass = LF.isClass(self)
  local function copy(key, value)
    if key == "__super" then return end
    if isClass then
      if isProperty(value) then
        value = deriveProperty(value)
      end
      LFClass.__setClassProperty(self, key, value)
    else
      self[key] = value
    end
  end

  local meta = CLASS_META[mixin]
  if meta ~= nil then
    for key in pairs(meta.own) do
      copy(key, meta.lookup[key])
    end
  else
    for key, value in pairs(mixin) do
      copy(key, value)
    end
  end
end

--- Returns the superclass of the class `self`, or `nil` for `LFObject`.
--- Class method only.
---@return LFObject?
function LFObject:superclass()
  LFClass.assertClassmethod(self)
  return rawget(self, "__super")
end

--- Tells whether `self` is an instance of exactly `cls`.
---@param cls LFObject
---@return boolean
function LFObject:instanceOf(cls)
  return getmetatable(self) == cls
end

--- Tells whether `self` is `cls`, a subclass of it, or an instance of either.
---@param cls LFObject
---@return boolean
function LFObject:kindOf(cls)
  local ccls = self
  if not LF.isClass(self) then ccls = getmetatable(self) end
  repeat
    if ccls == cls then return true end
    ccls = rawget(ccls, "__super")
  until ccls == nil
  return false
end

--- Tells whether the class `self` is a subclass of `cls`, directly or not.
--- A class is not a subclass of itself. Class method only.
---@param cls LFObject
---@return boolean
function LFObject:subclassOf(cls)
  LFClass.assertClassmethod(self)
  local ccls = rawget(self, "__super")
  while ccls ~= nil do
    if ccls == cls then return true end
    ccls = rawget(ccls, "__super")
  end
  return false
end

--- Tells whether `cls` is a subclass of the class `self`, directly or not.
--- Class method only.
---@param cls LFObject
---@return boolean
function LFObject:hasSubclass(cls)
  LFClass.assertClassmethod(self)
  cls = rawget(cls, "__super")
  while cls ~= nil do
    if cls == self then return true end
    cls = rawget(cls, "__super")
  end
  return false
end

--- Tells whether assigning the property `key` notifies its observers. Always
--- `true` by default; override it to notify by hand with
--- `notifyPropertyChange`.
---@param key string
---@return boolean
---@diagnostic disable-next-line: unused-local
function LFObject:automaticallyNotifiesObserversFor(key) -- luacheck: no unused args
  return true
end

--- Calls `action` whenever the property `key` of `self` is assigned a value
--- different from its current one.
---
--- With a function as `target` and no `action`, the function is called as
--- `target(sender, key, new, old)`. Otherwise `action` (a function or a
--- method name) is called on `target` as `action(target, sender, key, new,
--- old)`, and `target` is held weakly.
---@param key string
---@param target any|fun(sender: LFObject, key: string, new: any, old: any)
---@param action? LFAction
function LFObject:addObserver(key, target, action)
  assert(type(key) == "string", "LFObject:addObserver(): key must be a string!")
  local observers = rawget(self, "__observers")
  if observers == nil then
    observers = {}
    rawset(self, "__observers", observers)
  end

  local pobservers = observers[key]
  if pobservers == nil then
    pobservers = LFEvent()
    observers[key] = pobservers
  end

  pobservers:connect(target, action)
end

--- Removes an observer added with `addObserver`.
---
--- `obj:removeObserver(key, target, action)` removes it from one key;
--- `obj:removeObserver(target, action)` removes it from every key. Leaving out
--- `action` removes all of `target`'s actions.
---@param key string|any
---@param target? any
---@param action? LFAction
---@overload fun(self: LFObject, target: any, action?: LFAction)
function LFObject:removeObserver(key, target, action)
  local observers = rawget(self, "__observers")
  if observers == nil then return end

  if type(key) ~= "string" then
    action = target
    target = key

    local delete = {}
    local n1, n2 = 0, 0

    for k, event in pairs(observers) do
      n1 = n1 + 1
      event:disconnect(target, action)
      if not event:hasConnections() then
        delete[k] = true
        n2 = n2 + 1
      end
    end

    if n1 == n2 then
      rawset(self, "__observers", nil)
    else
      for k in pairs(delete) do
        observers[k] = nil
      end
    end
  else
    local event = observers[key]
    if event ~= nil then
      event:disconnect(target, action)
      if not event:hasConnections() then
        observers[key] = nil
        if next(observers, nil) == nil then
          rawset(self, "__observers", nil)
        end
      end
    end
  end
end

--- Notifies the observers of `key` by hand, e.g. after changing a table held
--- by a property in place.
---@param key string
---@param new? any The new value; defaults to the property's current value.
---@param old? any The old value, if known.
function LFObject:notifyPropertyChange(key, new, old)
  local observers = rawget(self, "__observers")
  if observers ~= nil then
    local event = observers[key]
    if event ~= nil then
      if new == nil then new = self[key] end
      event(self, key, new, old)
    end
  end
end

-- Turn LFObject into a class: move its methods into the lookup table.
do
  local methods = {}
  for key, value in pairs(LFObject) do
    methods[key] = value
  end
  for key in pairs(methods) do
    rawset(LFObject, key, nil)
  end
  makeClass(LFObject)
  for key, value in pairs(methods) do
    LFObject[key] = value
  end
end

--------------------------------------------------------------------------------
-- LFProperty: Property declarations
--------------------------------------------------------------------------------

--- Creates a property declaration, either as `LFProperty(ivar, get, set)` or
--- as `LFProperty{ ivar = ..., get = ..., set = ... }`. All arguments are
--- optional. This is the `__call` of `LFProperty`.
---@package
---@param ivarOrArgs? string|LFPropertyArgs
---@param getter? LFGetter
---@param setter? LFSetter
---@return LFProperty
function LFProperty:__createProperty(ivarOrArgs, getter, setter)
  if type(ivarOrArgs) == "table" then
    getter = ivarOrArgs.get
    setter = ivarOrArgs.set
    ivarOrArgs = ivarOrArgs.ivar
  end

  local prop = {
    ivar = ivarOrArgs,
    get = getter,
    set = setter
  }

  setmetatable(prop, LFProperty --[[@as table]])

  return prop
end

setmetatable(LFProperty --[[@as table]], { __call = LFProperty.__createProperty })

--------------------------------------------------------------------------------
-- LFWeakProperty: Properties holding a weak reference
--------------------------------------------------------------------------------

--- Getter of weak properties. The instance variable holds a weak table with
--- the value at index 1.
---@package
---@param self LFObject
---@param ivar string
---@return any
function LFWeakProperty.__get(self, ivar)
  local value = rawget(self, ivar)
  if value == nil then
    return nil
  else
    return value[1]
  end
end

--- Setter of weak properties.
---@package
---@param self LFObject
---@param value any
---@param ivar string
function LFWeakProperty.__set(self, value, ivar)
  local cvalue = rawget(self, ivar)
  if cvalue == nil then
    cvalue = setmetatable({ value }, { __mode = "v" })
    rawset(self, ivar, cvalue)
  else
    cvalue[1] = value
  end
end

--- Creates a weak property declaration. This is the `__call` of
--- `LFWeakProperty`.
---@package
---@param ivar? string
---@return LFProperty
function LFWeakProperty:__createProperty(ivar)
  return LFProperty(ivar, LFWeakProperty.__get, LFWeakProperty.__set)
end

setmetatable(LFWeakProperty --[[@as table]], { __call = LFWeakProperty.__createProperty })

--------------------------------------------------------------------------------
-- LFEnum: Enumerations
--------------------------------------------------------------------------------

LFEnum.__index = LFEnum

--- Creates an enum, either from names (`LFEnum("A", "B")`, numbered from 1)
--- or from a table of names and ordinals (`LFEnum{ A = 1, B = 2 }`). A member
--- may not be named like a method of `LFEnum`, such as `isMember`. This is
--- the `__call` of `LFEnum`.
---@package
---@param t string|table<string, integer>
---@param ... string
---@return LFEnum
function LFEnum:__createEnum(t, ...)
  local en = {}
  local memberMeta = {}

  setmetatable(en, LFEnum --[[@as table]])
  ENUM_MEMBER_META[en] = memberMeta

  local function add(name, ordinal)
    if LFEnum[name] ~= nil then
      error("LFEnum: '" .. tostring(name) .. "' is reserved and cannot be a member name!", 3)
    end
    local value = setmetatable({ ordinal = ordinal, name = name }, memberMeta)
    en[ordinal] = value
    en[name] = value
  end

  if type(t) == "table" then
    for name, ordinal in pairs(t) do
      add(name, ordinal)
    end
  else
    for ordinal, name in ipairs{t, ...} do
      add(name, ordinal)
    end
  end

  return en
end

--- Tells whether `obj` is a member of this enum.
---@param obj any
---@return boolean
function LFEnum:isMember(obj)
  return metatableOf(obj) == ENUM_MEMBER_META[self]
end

setmetatable(LFEnum --[[@as table]], { __call = LFEnum.__createEnum })

--------------------------------------------------------------------------------
-- LFEvent: Event broadcasting
--------------------------------------------------------------------------------

LFEvent.__index = LFEvent

--- Creates an event without handlers. This is the `__call` of `LFEvent`.
---@package
---@return LFEvent
function LFEvent.__createEvent()
  local ret = {
    sfuns = {},
    sobjs = setmetatable({}, { __mode = "k" })
  }

  setmetatable(ret, LFEvent --[[@as table]])

  return ret
end

--- Dispatches the event: calls every handler with the given arguments.
--- Handlers on a target object get the target first.
---@param ... any
function LFEvent:__call(...)
  local funs = {}
  for i, entry in ipairs(self.sfuns) do
    funs[i] = entry
  end

  local objs, n = {}, 0
  for o, entries in pairs(self.sobjs) do
    for _, entry in ipairs(entries) do
      objs[n + 1] = o
      objs[n + 2] = entry
      n = n + 2
    end
  end

  for _, entry in ipairs(funs) do
    if not entry.removed then
      entry.fn(...)
    end
  end

  for i = 1, n, 2 do
    local o, entry = objs[i], objs[i + 1]
    if not entry.removed then
      local f = entry.action
      if type(f) == "function" then
        f(o, ...)
      else
        o[f](o, ...)
      end
    end
  end
end

--- Connects a handler: either a function (`event:connect(fn)`), or a target
--- object with an action (`event:connect(target, action)`), where the action
--- is a function or the name of a method of `target`. Targets are held
--- weakly. Connecting the same handler twice calls it twice.
---@param target any|fun(...: any)
---@param action? LFAction Required unless `target` is a function.
function LFEvent:connect(target, action)
  if type(target) == "function" then
    table.insert(self.sfuns, { fn = target })
  else
    assert(action ~= nil, "LFEvent: Cannot connect a non-function target without action!")
    local entries = self.sobjs[target]
    if entries == nil then
      self.sobjs[target] = { { action = action } }
    else
      table.insert(entries, { action = action })
    end
  end
end

--- Disconnects a handler connected with `connect`: a function, one action of
--- a target, or every action of a target when `action` is left out. Removes
--- one connection per call when the same handler was connected more than
--- once.
---@param target any|fun(...: any)
---@param action? LFAction
function LFEvent:disconnect(target, action)
  if type(target) == "function" then
    for i, entry in ipairs(self.sfuns) do
      if entry.fn == target then
        entry.removed = true
        table.remove(self.sfuns, i)
        return
      end
    end
    return
  end

  local entries = self.sobjs[target]
  if entries == nil then return end

  if action == nil then
    for _, entry in ipairs(entries) do
      entry.removed = true
    end
    self.sobjs[target] = nil
    return
  end

  for i, entry in ipairs(entries) do
    if entry.action == action then
      entry.removed = true
      table.remove(entries, i)
      if entries[1] == nil then
        self.sobjs[target] = nil
      end
      return
    end
  end
end

--- Tells whether any handler is connected.
---@return boolean
function LFEvent:hasConnections()
  if self.sfuns[1] then
    return true
  else
    return next(self.sobjs, nil) ~= nil
  end
end

setmetatable(LFEvent --[[@as table]], { __call = LFEvent.__createEvent })

--------------------------------------------------------------------------------
-- LFNotificationCenter: Event dispatch by key
--------------------------------------------------------------------------------

LFNotificationCenter.__index = LFNotificationCenter

--- Creates a notification center without observers. This is the `__call` of
--- `LFNotificationCenter`.
---@package
---@return LFNotificationCenter
function LFNotificationCenter.__createNotificationCenter()
  local ret = {
    observers = {}
  }

  setmetatable(ret, LFNotificationCenter --[[@as table]])

  return ret
end

--- Adds an observer for notifications posted under `key`. `target` and
--- `action` work as in `LFEvent:connect`.
---@param key any
---@param target any|fun(...: any)
---@param action? LFAction
function LFNotificationCenter:addObserverForKey(key, target, action)
  local event = self.observers[key]
  if event == nil then
    event = LFEvent()
    self.observers[key] = event
  end

  event:connect(target, action)
end

--- Removes an observer from notifications posted under `key`. `target` and
--- `action` work as in `LFEvent:disconnect`.
---@param key any
---@param target any|fun(...: any)
---@param action? LFAction
function LFNotificationCenter:removeObserverForKey(key, target, action)
  local observers = self.observers
  local event = observers[key]
  if event ~= nil then
    event:disconnect(target, action)
    if not event:hasConnections() then
      observers[key] = nil
    end
  end
end

--- Removes an observer from every key. `target` and `action` work as in
--- `LFEvent:disconnect`.
---@param target any|fun(...: any)
---@param action? LFAction
function LFNotificationCenter:removeObserver(target, action)
  local observers = self.observers
  local delete = {}

  for key, event in pairs(observers) do
    event:disconnect(target, action)
    if not event:hasConnections() then
      delete[key] = true
    end
  end

  for key in pairs(delete) do
    observers[key] = nil
  end
end

--- Tells whether any observer is registered.
---@return boolean
function LFNotificationCenter:hasObservers()
  return next(self.observers, nil) ~= nil
end

--- Posts a notification: calls the observers of `key` with the remaining
--- arguments.
---@param key any
---@param ... any
function LFNotificationCenter:postNotification(key, ...)
  local event = self.observers[key]
  if event ~= nil then
    event(...)
  end
end

setmetatable(LFNotificationCenter --[[@as table]], { __call = LFNotificationCenter.__createNotificationCenter })

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

LF.Class = LFClass
LF.Object = LFObject
LF.Property = LFProperty
LF.WeakProperty = LFWeakProperty
LF.Enum = LFEnum
LF.Event = LFEvent
LF.NotificationCenter = LFNotificationCenter

--- Installs the `LF*` names (`LF`, `LFClass`, `LFObject`, ...) into `env`, or
--- into the global table if `env` is left out.
---@param env? table
---@return LF
function LF.exportGlobals(env)
  env = env or _G
  env.LF = LF
  env.LFClass = LFClass
  env.LFObject = LFObject
  env.LFProperty = LFProperty
  env.LFWeakProperty = LFWeakProperty
  env.LFEnum = LFEnum
  env.LFEvent = LFEvent
  env.LFNotificationCenter = LFNotificationCenter
  return LF
end

return LF
