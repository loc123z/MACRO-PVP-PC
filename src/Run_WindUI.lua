-- Zen Hub WindUI Runner for Executor Workspace
-- Copy thư mục ZEN_WINDUI vào Workspace/ZenHub_WindUI rồi chạy file này.

local mainPath = "ZenHub_WindUI/Main.lua"

assert(type(isfile) == "function", "Executor does not provide isfile().")
assert(type(readfile) == "function", "Executor does not provide readfile().")
assert(type(loadstring) == "function", "Executor does not provide loadstring().")
assert(isfile(mainPath), "Missing " .. mainPath .. " in Executor Workspace.")

local source = readfile(mainPath)
local chunk, compileError = loadstring(source, "@" .. mainPath)
assert(chunk, "Could not compile " .. mainPath .. ": " .. tostring(compileError))

local ctx = chunk()
assert(type(ctx) == "table" and ctx.Core and ctx.Core.State.Initialized == true, "Zen Hub WindUI did not initialize.")

return ctx
