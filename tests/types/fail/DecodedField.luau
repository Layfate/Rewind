--!strict
-- expect-error: Expected this to be 'string', but got 'number'
local Rewind = require("../../../src")

local Packet = Rewind.Codec.array(Rewind.Codec.struct({ tick = Rewind.Codec.u32 }), 8)
local packet = Packet:decode(buffer.create(0))
if packet then
	local wrong: string = packet[1].tick
	print(wrong)
end
return nil
