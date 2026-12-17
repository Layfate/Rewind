--!nonstrict
local Rewind = require("../src")

local Codec = Rewind.Codec

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function roundTrip(codec, value)
		local decoded, err = codec:decode(codec:encode(value))
		expect(err).toBeNil()
		return decoded
	end

	local function bytes(...)
		local list = { ... }
		local data = buffer.create(#list)
		for index, byte in list do
			buffer.writeu8(data, index - 1, byte)
		end
		return data
	end

	describe("primitives", function()
		it("round-trips integers at their limits", function()
			expect(roundTrip(Codec.u8, 255)).toBe(255)
			expect(roundTrip(Codec.u16, 65535)).toBe(65535)
			expect(roundTrip(Codec.u32, 4294967295)).toBe(4294967295)
			expect(roundTrip(Codec.i8, -128)).toBe(-128)
			expect(roundTrip(Codec.i16, -32768)).toBe(-32768)
			expect(roundTrip(Codec.i32, -2147483648)).toBe(-2147483648)
		end)

		it("refuses to encode integers that don't fit", function()
			expect(function()
				Codec.u8:encode(256)
			end).toThrow("u8 must be a whole number from 0 to 255")
			expect(function()
				Codec.u8:encode(1.5)
			end).toThrow("u8")
		end)

		it("round-trips floats and refuses NaN both ways", function()
			expect(roundTrip(Codec.f64, math.pi)).toBe(math.pi)
			expect(roundTrip(Codec.f32, 0.5)).toBe(0.5)
			expect(function()
				Codec.f32:encode(0 / 0)
			end).toThrow("finite")
			local nan = buffer.create(4)
			buffer.writef32(nan, 0, 0 / 0)
			local value, err = Codec.f32:decode(nan)
			expect(value).toBeNil()
			expect(err).toContain("not a finite number")
		end)

		it("bools are one byte and only 0 or 1", function()
			expect(Codec.bool:size(true)).toBe(1)
			expect(roundTrip(Codec.bool, true)).toBe(true)
			expect(roundTrip(Codec.bool, false)).toBe(false)
			expect(select(2, Codec.bool:decode(bytes(2)))).toContain("bool byte is 2")
		end)

		it("vector3 round-trips through f32", function()
			local value = roundTrip(Codec.vector3, vector.create(1, -2.5, 3))
			expect(value.x).toBe(1)
			expect(value.y).toBe(-2.5)
			expect(value.z).toBe(3)
		end)
	end)

	describe("ranged", function()
		it("is two bytes and keeps the ends and middle exact", function()
			local stick = Codec.ranged(-1, 1)
			expect(stick:size(0)).toBe(2)
			expect(roundTrip(stick, -1)).toBe(-1)
			expect(roundTrip(stick, 0)).toBe(0)
			expect(roundTrip(stick, 1)).toBe(1)
			expect(roundTrip(stick, 0.3)).toBeCloseTo(0.3, 1e-4)
		end)

		it("clamps out-of-range values", function()
			expect(roundTrip(Codec.ranged(0, 10), 50)).toBe(10)
		end)

		it("refuses a step past the range", function()
			expect(select(2, Codec.ranged(0, 1):decode(bytes(255, 255)))).toContain("out of range")
		end)

		it("quantize gives the value the other side will decode", function()
			local stick = Codec.ranged(-1, 1)
			local quantized = stick:quantize(0.123456)
			expect(roundTrip(stick, quantized)).toBe(quantized)
		end)
	end)

	describe("string and enum", function()
		it("round-trips strings within the limit", function()
			local name = Codec.string(16)
			expect(name:size("hello")).toBe(6)
			expect(roundTrip(name, "héllo")).toBe("héllo")
			expect(function()
				name:encode(string.rep("x", 17))
			end).toThrow("more than the 16 allowed")
		end)

		it("refuses a length prefix over the limit and invalid UTF-8", function()
			local name = Codec.string(4)
			expect(select(2, name:decode(bytes(200)))).toContain("more than the 4 allowed")
			expect(select(2, name:decode(bytes(1, 255)))).toContain("UTF-8")
		end)

		it("enums are a one-byte index", function()
			local weapon = Codec.enum({ "Sword", "Bow", "Staff" })
			expect(weapon:size("Bow")).toBe(1)
			expect(roundTrip(weapon, "Staff")).toBe("Staff")
			expect(select(2, weapon:decode(bytes(3)))).toContain("out of range")
			expect(function()
				weapon:encode("Axe")
			end).toThrow("isn't in the list")
		end)
	end)

	describe("encoding what the other side would refuse", function()
		it("errors for numbers too big for an f32", function()
			expect(function()
				Codec.f32:encode(1e300)
			end).toThrow("f32 can't hold")
			expect(function()
				Codec.f32:encode(-(2 ^ 128 - 2 ^ 103))
			end).toThrow("f32 can't hold")
			-- The largest f32 is fine.
			local largest = 2 ^ 128 - 2 ^ 104
			expect(Codec.f32:decode(Codec.f32:encode(largest))).toBe(largest)
			expect(Codec.f64:decode(Codec.f64:encode(1e300))).toBe(1e300)
		end)

		it("errors for strings that aren't valid UTF-8", function()
			expect(function()
				Codec.string(10):encode("\255")
			end).toThrow("UTF-8")
		end)
	end)

	describe("composites", function()
		local Input = Codec.struct({
			move = Codec.struct({ x = Codec.ranged(-1, 1), z = Codec.ranged(-1, 1) }),
			jump = Codec.bool,
			emote = Codec.optional(Codec.enum({ "Wave", "Dance" })),
		})
		local Packet = Codec.array(Codec.struct({ tick = Codec.u32, input = Input }), 8)

		it("round-trips nested structs, optionals and arrays", function()
			local packet = {
				{ tick = 41, input = { move = { x = 1, z = 0 }, jump = false } },
				{ tick = 42, input = { move = { x = -1, z = 1 }, jump = true, emote = "Dance" } },
			}
			expect(roundTrip(Packet, packet)).toEqual(packet)
		end)

		it("is compact: no field names on the wire", function()
			-- count + 2 * (tick 4 + move 4 + jump 1 + emote flag 1)
			local packet = {
				{ tick = 1, input = { move = { x = 0, z = 0 }, jump = false } },
				{ tick = 2, input = { move = { x = 0, z = 0 }, jump = false } },
			}
			expect(Packet:size(packet)).toBe(1 + 2 * 10)
		end)

		it("names the field that failed to encode", function()
			expect(function()
				Input:encode({ move = { x = 0, z = 0 }, jump = "yes" })
			end).toThrow("jump: bool must be a boolean")
		end)

		it("refuses arrays over maxCount, truncated buffers and trailing bytes", function()
			expect(select(2, Packet:decode(bytes(9)))).toContain("more than the 8 allowed")
			expect(select(2, Packet:decode(bytes(1, 0, 0)))).toContain("too short")
			local valid = Codec.u8:encode(5)
			local padded = buffer.create(2)
			buffer.copy(padded, 0, valid)
			expect(select(2, Codec.u8:decode(padded))).toContain("trailing")
		end)

		it("decode never errors on junk", function()
			local seed = 12345
			for _ = 1, 500 do
				local length = seed % 40
				local data = buffer.create(length)
				for index = 0, length - 1 do
					seed = (seed * 1103515245 + 12345) % 2147483648
					buffer.writeu8(data, index, seed % 256)
				end
				seed += 1
				local ok = pcall(Packet.decode, Packet, data)
				expect(ok).toBe(true)
			end
			expect(select(2, Packet:decode("not a buffer"))).toContain("expected a buffer")
		end)
	end)
end
