--!strict
--[=[
	Compact binary encoding into a `buffer`, for UnreliableRemoteEvent
	(whose payloads must stay small) and anything else that sends a lot.

	  local Input = Codec.struct({
	      move = Codec.struct({ x = Codec.ranged(-1, 1), z = Codec.ranged(-1, 1) }),
	      jump = Codec.bool,
	  })
	  local Packet = Codec.array(Codec.struct({ tick = Codec.u32, input = Input }), 8)
	  type Packet = typeof(Packet.Type)

	  remote:FireServer(Packet:encode(predictor:recentInputs(3)))
	  -- on the server, the client is untrusted:
	  local packet, err = Packet:decode(data)

	decode() never errors. A truncated, oversized or malformed buffer, a
	NaN or infinite float, invalid UTF-8, or a bad enum index returns nil
	and a reason. Struct fields are written in sorted name order, so the
	client and server agree on the layout without extra bytes.
]=]

export type Codec<T> = {
	--- Type-only. Always nil at runtime; use `typeof(codec.Type)`.
	Type: T,
	kind: string,
	--- Encodes `value`. Errors if it doesn't fit (a bug on the sending side).
	encode: (self: any, value: T) -> buffer,
	--- Decodes an untrusted buffer. Never errors; returns nil and a reason.
	decode: (self: any, data: unknown) -> (T?, string?),
	--- The number of bytes `value` encodes to.
	size: (self: any, value: T) -> number,
	--- `value` after a round trip: what the other side will decode. Predict
	--- with the quantized input so the client simulates exactly what the
	--- server will.
	quantize: (self: any, value: T) -> T,
}

-- Maps `Codec<T>` to `T`. Needs Luau's new type solver.
-- selene: allow(undefined_variable)
type function TypeOf(codec: type): type
	if codec:is("table") then
		local inner = codec:readproperty(types.singleton("Type"))
		if inner then
			return inner
		end
	end
	return types.unknown
end

-- Maps `{ a: Codec<A>, b: Codec<B> }` to `{ a: A, b: B }`.
-- selene: allow(undefined_variable)
type function StructOf(shape: type): type
	local out = types.newtable()
	for key, prop in shape:properties() do
		local codec = prop.read
		if codec and codec:is("table") then
			local inner = codec:readproperty(types.singleton("Type"))
			if inner then
				out:setproperty(key, inner)
			end
		end
	end
	return out
end

type Node = {
	kind: string,
	_size: (value: any) -> number,
	_write: (data: buffer, offset: number, value: any) -> number,
	_read: (data: buffer, offset: number) -> (any, number),
}

local PREFIX = "[Rewind] "

local Methods = {}

function Methods.encode(self: Node, value: any): buffer
	local ok, size = pcall(self._size, value)
	if not ok then
		error(PREFIX .. "Codec:encode: " .. tostring(size), 2)
	end
	local data = buffer.create(size)
	self._write(data, 0, value)
	return data
end

function Methods.decode(self: Node, data: unknown): (any, string?)
	if type(data) ~= "buffer" then
		return nil, "expected a buffer, got " .. typeof(data)
	end
	local ok, value, offset = pcall(self._read, data, 0)
	if not ok then
		return nil, tostring(value)
	end
	if offset ~= buffer.len(data) then
		return nil, ("%d unexpected trailing bytes"):format(buffer.len(data) - offset)
	end
	return value, nil
end

function Methods.size(self: Node, value: any): number
	return self._size(value)
end

function Methods.quantize(self: Node, value: any): any
	local data = (self :: any):encode(value)
	local decoded = self._read(data, 0)
	return decoded
end

local CodecMeta = {
	__index = Methods,
	__tostring = function(self: Node)
		return "Rewind.Codec." .. self.kind
	end,
}

local function make(node: Node): any
	return setmetatable(node :: any, CodecMeta)
end

local function isCodec(value: any): boolean
	return type(value) == "table" and getmetatable(value) == CodecMeta
end

-- Errors raised while reading or sizing. Level 0: the message is the reason.
local function fail(message: string): never
	error(message, 0)
end

local function need(data: buffer, offset: number, bytes: number)
	if offset + bytes > buffer.len(data) then
		fail("buffer too short")
	end
end

-- Vector3.new on Roblox; Luau's native vector elsewhere (Lune, the Luau CLI).
-- They're the same runtime type, so encoding accepts either.
local makeVector: (x: number, y: number, z: number) -> Vector3 = if (Vector3 :: any) ~= nil
	then Vector3.new
	else (vector :: any).create

local function isFinite(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function integer(kind: string, bytes: number, min: number, max: number, read: any, write: any): any
	return make({
		kind = kind,
		_size = function(value)
			if type(value) ~= "number" or value % 1 ~= 0 or value < min or value > max then
				fail(("%s must be a whole number from %d to %d, got %s"):format(kind, min, max, tostring(value)))
			end
			return bytes
		end,
		_write = function(data, offset, value)
			write(data, offset, value)
			return offset + bytes
		end,
		_read = function(data, offset)
			need(data, offset, bytes)
			return read(data, offset), offset + bytes
		end,
	})
end

-- The smallest number that rounds to infinity as an f32: 2^128 - 2^103.
local F32_OVERFLOW = 2 ^ 128 - 2 ^ 103

local function float(kind: string, bytes: number, limit: number, read: any, write: any): any
	return make({
		kind = kind,
		_size = function(value)
			if type(value) ~= "number" or not isFinite(value) then
				fail(("%s must be a finite number, got %s"):format(kind, tostring(value)))
			end
			if math.abs(value) >= limit then
				fail(("%s can't hold %s"):format(kind, tostring(value)))
			end
			return bytes
		end,
		_write = function(data, offset, value)
			write(data, offset, value)
			return offset + bytes
		end,
		_read = function(data, offset)
			need(data, offset, bytes)
			local value = read(data, offset)
			if not isFinite(value) then
				fail(kind .. " is not a finite number")
			end
			return value, offset + bytes
		end,
	})
end

local Codec = {}

Codec.u8 = integer("u8", 1, 0, 255, buffer.readu8, buffer.writeu8) :: Codec<number>
Codec.u16 = integer("u16", 2, 0, 65535, buffer.readu16, buffer.writeu16) :: Codec<number>
Codec.u32 = integer("u32", 4, 0, 4294967295, buffer.readu32, buffer.writeu32) :: Codec<number>
Codec.i8 = integer("i8", 1, -128, 127, buffer.readi8, buffer.writei8) :: Codec<number>
Codec.i16 = integer("i16", 2, -32768, 32767, buffer.readi16, buffer.writei16) :: Codec<number>
Codec.i32 = integer("i32", 4, -2147483648, 2147483647, buffer.readi32, buffer.writei32) :: Codec<number>
--- 32-bit float: about 7 significant digits. NaN and infinity are refused.
Codec.f32 = float("f32", 4, F32_OVERFLOW, buffer.readf32, buffer.writef32) :: Codec<number>
--- 64-bit float: a full Luau number. NaN and infinity are refused.
Codec.f64 = float("f64", 8, math.huge, buffer.readf64, buffer.writef64) :: Codec<number>

--- One byte: 0 or 1. Any other byte is refused.
Codec.bool = make({
	kind = "bool",
	_size = function(value)
		if type(value) ~= "boolean" then
			fail("bool must be a boolean, got " .. typeof(value))
		end
		return 1
	end,
	_write = function(data, offset, value)
		buffer.writeu8(data, offset, if value then 1 else 0)
		return offset + 1
	end,
	_read = function(data, offset)
		need(data, offset, 1)
		local byte = buffer.readu8(data, offset)
		if byte > 1 then
			fail("bool byte is " .. byte)
		end
		return byte == 1, offset + 1
	end,
}) :: Codec<boolean>

--- A Vector3 as three f32s: 12 bytes. Non-finite components are refused.
Codec.vector3 = make({
	kind = "vector3",
	_size = function(value)
		if type(value) ~= "vector" then
			fail("vector3 must be a Vector3, got " .. typeof(value))
		end
		local v = value :: Vector3
		if not (isFinite(v.X) and isFinite(v.Y) and isFinite(v.Z)) then
			fail("vector3 must have finite components")
		end
		return 12
	end,
	_write = function(data, offset, value)
		local v = value :: Vector3
		buffer.writef32(data, offset, v.X)
		buffer.writef32(data, offset + 4, v.Y)
		buffer.writef32(data, offset + 8, v.Z)
		return offset + 12
	end,
	_read = function(data, offset)
		need(data, offset, 12)
		local x, y, z = buffer.readf32(data, offset), buffer.readf32(data, offset + 4), buffer.readf32(data, offset + 8)
		if not (isFinite(x) and isFinite(y) and isFinite(z)) then
			fail("vector3 has a component that isn't finite")
		end
		return makeVector(x, y, z), offset + 12
	end,
}) :: Codec<Vector3>

-- An even number of steps puts the middle of the range exactly on a step,
-- so 0 in ranged(-1, 1) decodes as exactly 0 (a stick at rest stays at rest).
local RANGED_STEPS = 65534

--- A number from `min` to `max` in 2 bytes (65535 levels). Values outside
--- the range are clamped when encoding. `min`, `max` and the midpoint
--- decode exactly. Good for stick directions, angles and anything else with
--- a known range.
function Codec.ranged(min: number, max: number): Codec<number>
	if type(min) ~= "number" or type(max) ~= "number" or not (min < max) or not isFinite(max - min) then
		error(PREFIX .. "Codec.ranged: needs finite numbers with min < max", 2)
	end
	local span = max - min
	return make({
		kind = "ranged",
		_size = function(value)
			if type(value) ~= "number" or value ~= value then
				fail("ranged must be a number, got " .. tostring(value))
			end
			return 2
		end,
		_write = function(data, offset, value)
			local clamped = math.clamp(value, min, max)
			buffer.writeu16(data, offset, math.round((clamped - min) / span * RANGED_STEPS))
			return offset + 2
		end,
		_read = function(data, offset)
			need(data, offset, 2)
			local step = buffer.readu16(data, offset)
			if step > RANGED_STEPS then
				fail("ranged value is out of range")
			end
			return min + step / RANGED_STEPS * span, offset + 2
		end,
	})
end

--- A UTF-8 string of at most `maxBytes` bytes (up to 65535), length-prefixed.
function Codec.string(maxBytes: number): Codec<string>
	if type(maxBytes) ~= "number" or maxBytes < 0 or maxBytes > 65535 or maxBytes % 1 ~= 0 then
		error(PREFIX .. "Codec.string: maxBytes must be a whole number from 0 to 65535", 2)
	end
	local prefix = if maxBytes <= 255 then 1 else 2
	return make({
		kind = "string",
		_size = function(value)
			if type(value) ~= "string" then
				fail("string must be a string, got " .. typeof(value))
			end
			if #value > maxBytes then
				fail(("string is %d bytes, more than the %d allowed"):format(#value, maxBytes))
			end
			if utf8.len(value) == nil then
				fail("string isn't valid UTF-8")
			end
			return prefix + #value
		end,
		_write = function(data, offset, value)
			if prefix == 1 then
				buffer.writeu8(data, offset, #value)
			else
				buffer.writeu16(data, offset, #value)
			end
			buffer.writestring(data, offset + prefix, value)
			return offset + prefix + #value
		end,
		_read = function(data, offset)
			need(data, offset, prefix)
			local length = if prefix == 1 then buffer.readu8(data, offset) else buffer.readu16(data, offset)
			if length > maxBytes then
				fail(("string is %d bytes, more than the %d allowed"):format(length, maxBytes))
			end
			need(data, offset + prefix, length)
			local value = buffer.readstring(data, offset + prefix, length)
			if utf8.len(value) == nil then
				fail("string isn't valid UTF-8")
			end
			return value, offset + prefix + length
		end,
	})
end

--- One of up to 256 values, as a 1-byte index.
function Codec.enum<T>(values: { T }): Codec<T>
	if type(values) ~= "table" or #values == 0 or #values > 256 then
		error(PREFIX .. "Codec.enum: pass a list of 1 to 256 values", 2)
	end
	local list = table.clone(values)
	local indexOf: { [any]: number } = {}
	for index, value in list do
		if value == nil or indexOf[value] ~= nil then
			error(PREFIX .. "Codec.enum: values must be unique", 2)
		end
		indexOf[value] = index - 1
	end
	return make({
		kind = "enum",
		_size = function(value)
			if value == nil or indexOf[value] == nil then
				fail("enum value " .. tostring(value) .. " isn't in the list")
			end
			return 1
		end,
		_write = function(data, offset, value)
			buffer.writeu8(data, offset, indexOf[value])
			return offset + 1
		end,
		_read = function(data, offset)
			need(data, offset, 1)
			local value = list[buffer.readu8(data, offset) + 1]
			if value == nil then
				fail("enum index out of range")
			end
			return value, offset + 1
		end,
	})
end

--- `inner` or nil, with a 1-byte flag.
function Codec.optional<C>(inner: C): Codec<TypeOf<C>?>
	if not isCodec(inner) then
		error(PREFIX .. "Codec.optional: expected a codec", 2)
	end
	local node = (inner :: any) :: Node
	return make({
		kind = "optional",
		_size = function(value)
			return if value == nil then 1 else 1 + node._size(value)
		end,
		_write = function(data, offset, value)
			if value == nil then
				buffer.writeu8(data, offset, 0)
				return offset + 1
			end
			buffer.writeu8(data, offset, 1)
			return node._write(data, offset + 1, value)
		end,
		_read = function(data, offset)
			need(data, offset, 1)
			local flag = buffer.readu8(data, offset)
			if flag == 0 then
				return nil, offset + 1
			end
			if flag ~= 1 then
				fail("optional flag is " .. flag)
			end
			return node._read(data, offset + 1)
		end,
	})
end

--- A list of at most `maxCount` items (up to 65535), count-prefixed.
function Codec.array<C>(item: C, maxCount: number): Codec<{ TypeOf<C> }>
	if not isCodec(item) then
		error(PREFIX .. "Codec.array: expected a codec for the items", 2)
	end
	if type(maxCount) ~= "number" or maxCount < 0 or maxCount > 65535 or maxCount % 1 ~= 0 then
		error(PREFIX .. "Codec.array: maxCount must be a whole number from 0 to 65535", 2)
	end
	local node = (item :: any) :: Node
	local prefix = if maxCount <= 255 then 1 else 2
	return make({
		kind = "array",
		_size = function(value)
			if type(value) ~= "table" then
				fail("array must be a table, got " .. typeof(value))
			end
			local count = #value
			if count > maxCount then
				fail(("array has %d items, more than the %d allowed"):format(count, maxCount))
			end
			local size = prefix
			for index = 1, count do
				size += node._size(value[index])
			end
			return size
		end,
		_write = function(data, offset, value)
			local count = #value
			if prefix == 1 then
				buffer.writeu8(data, offset, count)
			else
				buffer.writeu16(data, offset, count)
			end
			local cursor = offset + prefix
			for index = 1, count do
				cursor = node._write(data, cursor, value[index])
			end
			return cursor
		end,
		_read = function(data, offset)
			need(data, offset, prefix)
			local count = if prefix == 1 then buffer.readu8(data, offset) else buffer.readu16(data, offset)
			if count > maxCount then
				fail(("array has %d items, more than the %d allowed"):format(count, maxCount))
			end
			local out = table.create(count)
			local cursor = offset + prefix
			for index = 1, count do
				out[index], cursor = node._read(data, cursor)
			end
			return out, cursor
		end,
	})
end

--- A table with named fields, written in sorted name order with no names
--- or separators on the wire.
function Codec.struct<S>(shape: S): Codec<StructOf<S>>
	if type(shape) ~= "table" then
		error(PREFIX .. "Codec.struct: expected a table of field codecs", 2)
	end
	local names: { string } = {}
	local fields: { [string]: Node } = {}
	for name, field in shape :: any do
		if type(name) ~= "string" then
			error(PREFIX .. "Codec.struct: field names must be strings", 2)
		end
		if not isCodec(field) then
			error(PREFIX .. ("Codec.struct: field '%s' is not a codec"):format(name), 2)
		end
		fields[name] = field
		table.insert(names, name)
	end
	table.sort(names)
	return make({
		kind = "struct",
		_size = function(value)
			if type(value) ~= "table" then
				fail("struct must be a table, got " .. typeof(value))
			end
			local size = 0
			for _, name in names do
				local ok, fieldSize = pcall(fields[name]._size, value[name])
				if not ok then
					fail(name .. ": " .. tostring(fieldSize))
				end
				size += fieldSize
			end
			return size
		end,
		_write = function(data, offset, value)
			local cursor = offset
			for _, name in names do
				cursor = fields[name]._write(data, cursor, value[name])
			end
			return cursor
		end,
		_read = function(data, offset)
			local out = {}
			local cursor = offset
			for _, name in names do
				out[name], cursor = fields[name]._read(data, cursor)
			end
			return out, cursor
		end,
	})
end

--- Whether `value` is a Rewind codec.
Codec.isCodec = isCodec

return Codec
