--!strict
--[=[
	Default interpolation and comparison for simulation states.

	  Lerp.default(a, b, alpha)   blends numbers, vectors (Vector3), CFrame,
	                              Vector2, Color3 and UDim2, and tables of
	                              those field by field. Anything else (booleans,
	                              strings, enums) keeps `a` until alpha reaches 1.
	  Lerp.close(a, b, epsilon)   whether two states match within `epsilon`,
	                              the same way, field by field.
]=]

local Lerp = {}

-- Vector3 on Roblox and Luau's native vector are the same runtime type.
local function magnitude(value: any): number
	return math.sqrt(value.X * value.X + value.Y * value.Y + value.Z * value.Z)
end

local HAS_LERP = {
	CFrame = true,
	Vector2 = true,
	Color3 = true,
	UDim2 = true,
}

local HAS_FUZZY_EQ = {
	CFrame = true,
	Vector2 = true,
}

function Lerp.default(a: any, b: any, alpha: number): any
	local kind = type(a)
	if kind ~= type(b) then
		return if alpha < 1 then a else b
	end
	if kind == "number" then
		return a + (b - a) * alpha
	elseif kind == "vector" then
		-- Vector3 (Luau's native vector).
		return a + (b - a) * alpha
	elseif kind == "table" then
		local out = {}
		for key, value in a do
			local other = b[key]
			out[key] = if other == nil then value else Lerp.default(value, other, alpha)
		end
		for key, value in b do
			if out[key] == nil then
				out[key] = value
			end
		end
		return out
	elseif kind == "userdata" and HAS_LERP[typeof(a)] and typeof(a) == typeof(b) then
		return a:Lerp(b, alpha)
	end
	return if alpha < 1 then a else b
end

function Lerp.close(a: any, b: any, epsilon: number): boolean
	if rawequal(a, b) then
		return true
	end
	local kind = type(a)
	if kind ~= type(b) then
		return false
	end
	if kind == "number" then
		return math.abs(a - b) <= epsilon
	elseif kind == "vector" then
		return magnitude(a - b) <= epsilon
	elseif kind == "table" then
		for key, value in a do
			if not Lerp.close(value, b[key], epsilon) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	elseif kind == "userdata" and HAS_FUZZY_EQ[typeof(a)] and typeof(a) == typeof(b) then
		return a:FuzzyEq(b, epsilon)
	end
	return a == b
end

return Lerp
