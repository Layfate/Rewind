--!strict
-- expect-error: Expected this to be 'boolean', but got 'number'
local Rewind = require("../../../src")

local Input = Rewind.Codec.struct({ jump = Rewind.Codec.bool, power = Rewind.Codec.u8 })
local data = Input:encode({ jump = 1, power = 2 })
return data
