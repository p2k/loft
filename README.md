# LOFT: Lua Object Foundation Toolkit

A small class system for Lua, loosely modelled on NeXTSTEP's Foundation. It
gives you classes with single inheritance and mixins, properties with optional
getters and setters, key-value observing, events, a notification center and
enums.

Requires Lua 5.2 or later; tested on 5.2, 5.3, 5.4 and 5.5. Everything is in
the single file `loft.lua`, which is fully annotated for the
[Lua language server](https://luals.github.io/).

## Usage

```lua
local LF = require "loft"
local LFClass, LFObject, LFProperty = LF.Class, LF.Object, LF.Property

local Point = LFClass(LFObject)
Point.x = LFProperty()
Point.y = LFProperty()

function Point:init(x, y)
  self.x, self.y = x, y
end

function Point:__tostring()
  return ("(%g, %g)"):format(self.x, self.y)
end

local p = Point(1, 2)
p:addObserver("x", function(sender, key, new, old)
  print(key, old, "->", new)
end)
p.x = 5          --> x  1  ->  5
print(p)         --> (5, 2)
```

To use the `LF*` names as globals instead, call `require("loft").exportGlobals()`.

## Concepts

- **Classes**: `LFClass(super, mixin, ...)` creates a subclass. Calling the
  class creates an instance and calls `init`. Metamethods such as `__tostring`
  or `__eq` are inherited by subclasses. Changes to a class reach its
  subclasses, including ones created earlier.
- **Calling the superclass**: name the class explicitly, as in
  `Point:superclass().init(self, ...)` or `Point.__super.init(self, ...)`.
  Don't use `self.__super`: it would always point to the parent of the
  instance's own class, which recurses forever in deeper hierarchies.
  Instances don't expose `__super`, so that mistake fails straight away.
- **Mixins**: tables or classes passed to `LFClass` (or to `cls:mixin(t)`) are
  copied into the class. From a class, only what it defines itself is copied.
- **Properties**: `LFProperty()` stores its value in an instance variable named
  `_<key>`. Give a different name with `LFProperty("storage")` (not the
  property's own name), and accessors with `function Cls.prop:get(ivar)` and
  `function Cls.prop:set(value, ivar)`. A subclass can override one accessor of
  an inherited property without affecting the superclass. `LFWeakProperty()`
  holds its value weakly.
- **Observing**: `obj:addObserver(key, target, action)` calls
  `action(target, obj, key, new, old)` when a property is assigned a different
  value. Use `obj:notifyPropertyChange(key)` after changing a table in place.
  Override `automaticallyNotifiesObserversFor(key)` to turn automatic
  notifications off.
- **Events**: an `LFEvent()` declared on a class becomes a separate event on
  each instance. Handlers are functions or `(target, action)` pairs, where
  action is a function or a method name. Targets are held weakly, and handlers
  may connect and disconnect while the event is dispatching.
- **Notification center**: `LFNotificationCenter()` dispatches events by key.
- **Enums**: `LFEnum("A", "B")` or `LFEnum{A = 1, B = 2}`. Members have
  `name` and `ordinal`. `isMember` can't be used as a member name.

## Type annotations

`loft.lua` carries [LuaLS annotations](https://luals.github.io/wiki/annotations/),
so editors using the Lua language server show documentation, complete names and
check types. To get the same for your own classes, declare them like this:

```lua
---@class Point : LFObject
---@field x number
---@field y number
---@operator call: Point
local Point = LFClass(LFObject, { x = LFProperty(), y = LFProperty() })

---@param x number
---@param y number
function Point:init(x, y)
  self.x, self.y = x, y
end
```

Use `---@operator call: Point` for the constructor, not `---@overload`: the
language server stops treating a class with an `@overload` as a table, and
then reports it as the wrong type wherever a superclass is expected. Document
the constructor's arguments on `init` instead.

## Development

The tests use [busted](https://lunarmodules.github.io/busted/) and live in
`spec/`. Linting uses [luacheck](https://github.com/lunarmodules/luacheck), and
type checks use [lua-language-server](https://luals.github.io/).

Setup, once (needs `hererocks`, a C compiler and network access):

```bash
brew install lua-language-server
```

```bash
pip3 install hererocks
```

```bash
scripts/setup-dev.sh
```

This builds Lua 5.2, 5.3, 5.4 and 5.5 with their own LuaRocks into the
git-ignored `.lua/` folder and installs busted (and luacheck) there. Pass
versions to set up only those, e.g. `scripts/setup-dev.sh 5.4`. The builds
contain absolute paths, so after moving the project, delete `.lua/` and run
the script again.

Then run the tests on every Lua version, luacheck and the type checks:

```bash
scripts/check.sh
```

Or run the tests on one version: `.lua/5.4/bin/busted`.

GitHub Actions runs the same checks on every push to `main` and on pull
requests (`.github/workflows/ci.yml`).

## License

MIT, see [LICENSE](LICENSE).
