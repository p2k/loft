-- luacheck configuration: https://luacheck.readthedocs.io/en/stable/config.html
std = "lua52"
exclude_files = { ".lua/" }
max_line_length = 120
-- Methods often ignore their implicit self: overrides, and the __call
-- constructors, whose self is the constructor table.
self = false

files["spec/"] = { std = "+busted" }
