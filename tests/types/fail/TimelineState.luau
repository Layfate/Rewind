--!strict
-- expect-error: Expected this to be 'number', but got 'string'
local Rewind = require("../../../src")

local timeline: Rewind.Timeline<number> = Rewind.Timeline.new()
timeline:push(1, "not a number")
return nil
