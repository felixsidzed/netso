--!nonstrict
--!optimize 2

local e = getfenv()
local getnilinstances = e.getnilinstances

local events, properties, enums, classes = {}, {}, {}, {}
local stringCache, optimizedStrings, contentPrefixes, sharedStrings = {}, {}, {}, {}

local Reader = {}
Reader.__index = Reader
do
	function Reader.new(data: buffer, offset: number?)
		return setmetatable({ data = data, offset = offset or 0 }, Reader)
	end

	function Reader:skip(n: number)
		self.offset += n
	end

	function Reader:readu8()
		local x = buffer.readu8(self.data, self.offset)
		self.offset += 1
		return x
	end

	function Reader:readi16()
		local x = buffer.readi16(self.data, self.offset)
		self.offset += 2
		return x
	end

	function Reader:readi32()
		local x = buffer.readi32(self.data, self.offset)
		self.offset += 4
		return x
	end

	function Reader:readu16()
		local x = buffer.readu16(self.data, self.offset)
		self.offset += 2
		return x
	end

	function Reader:readu32()
		local x = buffer.readu32(self.data, self.offset)
		self.offset += 4
		return x
	end

	function Reader:readf32()
		local x = buffer.readf32(self.data, self.offset)
		self.offset += 4
		return x
	end

	function Reader:readf64()
		local x = buffer.readf64(self.data, self.offset)
		self.offset += 8
		return x
	end

	function Reader:readu16be()
		local x = buffer.readu16(self.data, self.offset)
		self.offset += 2
		return bit32.byteswap(x)
	end

	function Reader:readu32be()
		local x = buffer.readu32(self.data, self.offset)
		self.offset += 4
		return bit32.byteswap(x)
	end

	function Reader:readi16be()
		local x = buffer.readi16(self.data, self.offset)
		self.offset += 2
		return bit32.byteswap(x)
	end

	function Reader:readi32be()
		local x = buffer.readi32(self.data, self.offset)
		self.offset += 4
		return bit32.byteswap(x)
	end

	function Reader:readf32be()
		local x = buffer.readf32(self.data, self.offset)
		self.offset += 4
		return bit32.byteswap(x)
	end

	function Reader:readf64be()
		local x = buffer.readf64(self.data, self.offset)
		self.offset += 8
		return bit32.byteswap(x)
	end

	function Reader:readvarint()
		local result = 0
		for i = 0, 9 do
			local value = self:readu8()
			result = bit32.bor(result, bit32.lshift(bit32.band(value, 0x7f), i * 7))
			if not bit32.btest(value, 0x80) then
				break
			end
		end
		return result
	end

	function Reader:readvarint64()
		local varint = self:readvarint()
		return bit32.bxor(bit32.rshift(varint, 1), -bit32.band(varint, 1))
	end

	function Reader:readref()
		if self:readvarint() ~= 0 then
			return self:readu32()
		end
		return nil
	end

	function Reader:readstr(size: number)
		local str = buffer.readstring(self.data, self.offset, size)
		self.offset += size
		return str
	end

	function Reader:readvarstr()
		return self:readstr(self:readvarint())
	end
end

--local nextReindex = 0
local ref2inst = setmetatable({}, { __mode = "v" })
local inst2ref = setmetatable({}, { __mode = "k" })

local function instbind(ref: number, inst: Instance)
	assert(type(ref) == "number", "ref must be a number")
	assert(typeof(inst) == "Instance", "inst must be an Instance")

	local oldInst = ref2inst[ref]
	if oldInst and oldInst ~= inst then
		inst2ref[oldInst] = nil
	end
	local oldRef = inst2ref[inst]
	if oldRef and oldRef ~= ref then
		ref2inst[oldRef] = nil
	end

	ref2inst[ref] = inst
	inst2ref[inst] = ref
end

local function instunbind(ref: number)
	local inst = ref2inst[ref]
	ref2inst[ref] = nil
	if inst then
		inst2ref[inst] = nil
	end
end

local function reindex(): boolean
	-- local now = os.clock()
	-- if now < nextReindex then
	-- 	return false
	-- end

	local function add(inst: Instance)
		local id = tonumber(inst:GetDebugId(math.huge))
		ref2inst[id] = inst
		inst2ref[inst] = id
	end

	add(game)
	for _, v in game:GetDescendants() do add(v) end
	if getnilinstances then
		for _, v in getnilinstances() do add(v) end
	end

	-- kinda expensive to do this i think -- imma take a nap lmk
	--nextReindex = os.clock() + math.max(0.5, (os.clock() - now) * 10)
	return true
end

local function instresolve(ref: number?): Instance?
	if ref == nil then
		return nil
	end

	local inst = ref2inst[ref]
	if inst == nil and reindex() then
		inst = ref2inst[ref]
	end
	return inst
end

local typedValue do
	local SQRT2_16383 = 16383 * math.sqrt(2)

	local QUATERNION_INDICES = {
		{ 2, 3, 4 },
		{ 1, 3, 4 },
		{ 1, 2, 4 },
		{ 1, 2, 3 },
	}

	local FACES = {
		{ 32, Enum.NormalId.Right },
		{ 16, Enum.NormalId.Top },
		{ 8, Enum.NormalId.Back },
		{ 4, Enum.NormalId.Left },
		{ 2, Enum.NormalId.Bottom },
		{ 1, Enum.NormalId.Front },
	}

	local AXES = {
		{ 4, Enum.Axis.X },
		{ 2, Enum.Axis.Y },
		{ 1, Enum.Axis.Z },
	}

	local ROT_MATRICES = {}
	do
		local columns = {
			{ 1, 0, 0 },
			{ 0, 1, 0 },
			{ 0, 0, 1 },
			{ -1, 0, 0 },
			{ 0, -1, 0 },
			{ 0, 0, -1 },
		}

		for i = 0, 35 do
			local a = columns[i // 6 + 1]
			local b = columns[i % 6 + 1]

			ROT_MATRICES[i + 1] = {
				a[1], b[1], a[2] * b[3] - b[2] * a[3],
				a[2], b[2], b[1] * a[3] - a[1] * b[3],
				a[3], b[3], a[1] * b[2] - b[1] * a[2],
			}
		end
	end

	local function zigzag(n)
		return if n % 2 == 1 then -(n + 1) / 2 else n / 2
	end

	local function decodeCFrame(p, valueType)
		local x, y, z = p:readf32be(), p:readf32be(), p:readf32be()
		local special = p:readu8()

		if special > 0 then
			if special > 36 then
				error("special rotmatrix oob")
			end
			return CFrame.new(x, y, z, table.unpack(ROT_MATRICES[special]))
		end

		if valueType == 0x1A then
			local r = table.create(9)
			for i = 1, 9 do
				r[i] = p:readf32be()
			end
			return CFrame.new(x, y, z, table.unpack(r))
		end

		local a = p:readu16be()
		local b = p:readu32()
		local mode = bit32.rshift(b, 30)
		local indices = QUATERNION_INDICES[mode + 1]

		local c0 = a / SQRT2_16383
		local c1 = bit32.rshift(bit32.lshift(b, 2), 17) / SQRT2_16383
		local c2 = bit32.band(b, 0x7FFF) / SQRT2_16383

		local q = { 0, 0, 0, 0 }
		q[indices[1]] = c0
		q[indices[2]] = c1
		q[indices[3]] = c2
		q[mode + 1] = math.sqrt(math.max(0, 1 - c0*c0 - c1*c1 - c2*c2))

		return CFrame.new(x, y, z, q[1], q[2], q[3], q[4])
	end

	local function decodeTable(p, isMap)
		local count = p:readvarint()
		local result = if isMap then {} else table.create(count)

		for i = 1, count do
			local key = if isMap then p:readstr(p:readvarint()) else i
			local valueType = p:readu8()
			local enum

			if valueType == 0x07 then
				enum = enums[p:readu16be() + 1]
			end

			result[key] = typedValue[valueType](p, enum)
		end

		return result
	end

	local function decodeContent(p)
		local id = p:readu8()
		local prefix = contentPrefixes[bit32.rshift(id, 1) + 1]

		if bit32.band(id, 1) == 0 then
			return prefix .. p:readstr(p:readvarint())
		end

		return prefix .. string.format("%.0f", zigzag(p:readvarint()))
	end

	local function shared(p, hash)
		local ref = sharedStrings[hash]

		if not ref then
			ref = { hash = hash, value = nil }
			sharedStrings[hash] = ref
			-- pending[hash] = true
			-- pendingCount += 1
		end

		return ref
	end

	typedValue = {
		[0x00] = function(p) return nil end,
		[0x01] = function(p)
			local index = p:readu8()
			if index == 0 then return "" end

			if index < 0x80 then
				local value = stringCache[index]
				if not value then
					error(string.format("string cache miss at index %d", index))
				end
				return value
			end

			local value = p:readstr(p:readu32())
			stringCache[bit32.band(index, 0x7F)] = value
			return value
		end,
		[0x02] = function(p) return p:readstr(p:readvarint()) end,
		[0x03] = function(p) return "<Server ProtectedString>" end,
		[0x04] = function(p) return "<ProtectedString1>" end,
		[0x05] = function(p) return "<Encrypted ProtectedString>" end,
		[0x06] = function(p) return "<Studio ProtectedString>" end,

		[0x07] = function(p, enum)
			local value = p:readvarint()
			return if enum then enum:FromValue(value) or value else value
		end,

		[0x08] = function(p) return p:readstr(p:readvarint()) end,
		[0x09] = function(p) return p:readu8() ~= 0 end,

		[0x0A] = function(p) return zigzag(p:readvarint()) end,
		[0x0B] = function(p) return p:readf32be() end,
		[0x0C] = function(p) return p:readf64be() end,

		[0x0D] = function(p)
			return UDim.new(p:readf32be(), p:readi32be())
		end,

		[0x0E] = function(p)
			local xs, xo = p:readf32be(), p:readi32be()
			local ys, yo = p:readf32be(), p:readi32be()
			return UDim2.new(xs, xo, ys, yo)
		end,

		[0x0F] = function(p)
			local o = Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
			local d = Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
			return Ray.new(o, d)
		end,

		[0x10] = function(p)
			local value = p:readu32()
			local list = {}
			for _, face in FACES do
				if bit32.btest(value, face[1]) then
					table.insert(list, face[2])
				end
			end
			return Faces.new(table.unpack(list))
		end,

		[0x11] = function(p)
			local value = p:readu32()
			local list = {}
			for _, axis in AXES do
				if bit32.btest(value, axis[1]) then
					table.insert(list, axis[2])
				end
			end
			return Axes.new(table.unpack(list))
		end,

		[0x12] = function(p) return BrickColor.new(p:readu16be()) end,

		[0x13] = function(p)
			return Color3.new(p:readf32be(), p:readf32be(), p:readf32be())
		end,

		[0x14] = function(p)
			local r, g = p:readu8(), p:readu8()
			return Color3.fromRGB(r, g, p:readu8())
		end,

		[0x15] = function(p)
			return Vector2.new(p:readf32be(), p:readf32be())
		end,

		[0x16] = function(p)
			return Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
		end,

		[0x18] = function(p)
			return Vector2int16.new(p:readi16be(), p:readi16be())
		end,

		[0x19] = function(p)
			return Vector3int16.new(p:readi16be(), p:readi16be(), p:readi16be())
		end,

		[0x1A] = function(p) return decodeCFrame(p, 0x1A) end,
		[0x1B] = function(p) return decodeCFrame(p, 0x1B) end,

		[0x1C] = function(p) return instresolve(p:readref()) end,

		[0x1D] = function(p) return decodeTable(p, false) end,
		[0x1E] = function(p) return decodeTable(p, false) end,
		[0x1F] = function(p) return decodeTable(p, true) end,
		[0x20] = function(p) return decodeTable(p, true) end,

		[0x21] = function(p) return decodeContent(p) end,

		[0x22] = function(p) return p:readvarint() end,

		[0x23] = function(p)
			local count = p:readu32()
			local points = table.create(count)

			for i = 1, count do
				local t, v = p:readf32be(), p:readf32be()
				points[i] = NumberSequenceKeypoint.new(t, v, p:readf32be())
			end

			return NumberSequence.new(points)
		end,

		[0x24] = function(p)
			local t, v = p:readf32be(), p:readf32be()
			return NumberSequenceKeypoint.new(t, v, p:readf32be())
		end,

		[0x25] = function(p)
			local min = p:readf32be()
			return NumberRange.new(min, p:readf32be())
		end,

		[0x26] = function(p)
			local count = p:readu32()
			local points = table.create(count)

			for i = 1, count do
				local t = p:readf32be()
				local r, g, b = p:readf32be(), p:readf32be(), p:readf32be()
				p:readf32be()
				points[i] = ColorSequenceKeypoint.new(t, Color3.new(r, g, b))
			end

			return ColorSequence.new(points)
		end,

		[0x27] = function(p)
			local t = p:readf32be()
			local r, g, b = p:readf32be(), p:readf32be(), p:readf32be()
			p:readf32be()
			return ColorSequenceKeypoint.new(t, Color3.new(r, g, b))
		end,

		[0x28] = function(p)
			local x1, y1 = p:readf32be(), p:readf32be()
			local x2, y2 = p:readf32be(), p:readf32be()
			return Rect.new(x1, y1, x2, y2)
		end,

		[0x29] = function(p)
			if p:readu8() == 0 then return nil end

			local d, f, e, fw = p:readf32be(), p:readf32be(), p:readf32be(), p:readf32be()
			return PhysicalProperties.new(d, f, e, fw, p:readf32be())
		end,

		[0x2A] = function(p)
			local a = Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
			local b = Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
			return Region3.new(a, b)
		end,

		[0x2B] = function(p)
			local a = Vector3int16.new(p:readi16be(), p:readi16be(), p:readi16be())
			local b = Vector3int16.new(p:readi16be(), p:readi16be(), p:readi16be())
			return { min = a, max = b }
		end,

		[0x2C] = function(p) return zigzag(p:readvarint()) end,

		[0x2D] = function(p)
			local position = Vector3.new(p:readf32be(), p:readf32be(), p:readf32be())
			local action = p:readu32()
			return PathWaypoint.new(position, Enum.PathWaypointAction:FromValue(action) or Enum.PathWaypointAction.Walk)
		end,

		[0x2E] = function(p)
			return shared(p, p:readstr(16))
		end,

		[0x2F] = function(p)
			local ref = shared(p, p:readstr(16))
			return { shared = ref, signature = p:readstr(p:readvarint()) }
		end,

		[0x30] = function(p)
			return p:readu32() * 4294967296 + p:readu32()
		end,

		[0x31] = function(p)
			local header = p:readu8()
			if header <= 0x7F then
				return p:readstr(if header == 0x7F then p:readvarint() else header)
			end

			header = bit32.band(header, 0x7F)
			return optimizedStrings[(if header ~= 0x7F then header else p:readvarint()) + 1]
		end,

		[0x33] = function(p)
			local flags = p:readu8()
			return {
				flags = flags,
				position = Vector3.new(p:readf32(), p:readf32(), p:readf32()),
			}
		end,

		[0x37] = function(p) return p:readvarint() end,
		[0x3D] = function(p) return decodeContent(p) end,
	}

	typedValue[0x08] = typedValue[0x02]
	typedValue[0x2C] = typedValue[0x0A]
	typedValue[0x37] = typedValue[0x22]
	typedValue[0x3D] = typedValue[0x21]
end

local schema = {
	loaded = false,
	
	enums = enums,
	events = events,
	classes = classes,
	properties = properties,

	zstddecompress = e.zstddecompress
}

local packetDecoder = {
	[0x0D] = {
		name = "property",
		read = function(p, len)
			local ref = p:readref()
			local prop = schema.properties[p:readu16() + 1]
			local versioned = p:readu8() == 1
			local value
			if p.offset < len then
				value = typedValue[prop[2]](p, prop[3])
			end
			return table.pack(instresolve(ref) or ref, prop[1], value, versioned), ref
		end,
	},
	[0x45] = {
		name = "marker",
		read = function(p)
			return table.pack(p:readu32())
		end,
	},
	[0x4F] = {
		name = "event",
		key = function(fields)
			return fields[2]
		end,
		read = function(p)
			local ref = p:readref()
			local event = schema.events[p:readu16() + 1]
			local out = table.pack(instresolve(ref) or ref, event.name)
			for _, arg in event.arguments do
				out.n += 1
				out[out.n] = typedValue[arg[1]](p, arg[2])
			end
			return out, ref
		end,
	},
	[0xBF] = {
		name = "instdestroy",
		read = function(p)
			p:skip(4)
			local ref = p:readref()
			local inst = instresolve(ref)
			if ref then
				instunbind(ref)
			end
			return table.pack(inst or ref), ref
		end,
	},
	[0xC2] = {
		name = "instcreate",
		read = function(p, len)
			local ref = p:readref()
			local class = schema.classes[p:readu16() + 1]
			local delete = p:readu8()
			local props, parentRef = {}, nil
			if p.offset < len then
				while true do
					local idx = p:readu8()
					if idx == 0xff then
						break
					end
					local prop = class.properties[idx + 1]
					props[prop[1]] = typedValue[prop[2]](p, prop[3])
				end
				if p.offset < len then
					parentRef = p:readref()
				end
			end

			return table.pack(instresolve(ref) or ref, class.name, delete, props, instresolve(parentRef) or parentRef), ref
		end,
	},
}

function schema.load(data: buffer)
	schema.loaded = true
	table.clear(enums)
	table.clear(events)
	table.clear(classes)
	table.clear(properties)
	table.clear(stringCache)
	table.clear(contentPrefixes)
	table.clear(optimizedStrings)

	-- horrible
	local p = Reader.new(buffer.fromstring(schema.zstddecompress(buffer.readstring(data, 9, buffer.readu32(data, 1)))))
	if p:readu8() >= 3 then
		p:skip(8)
	end

	for _ = 1, p:readvarint() do
		table.insert(enums, p:readvarstr())
		p:readu8()
	end

	local nclass = p:readvarint()
	p:readvarint()
	p:readvarint()

	for i = 1, nclass do
		local class = { name = p:readvarstr(), properties = {} }

		for _ = 1, p:readvarint() do
			local propName = p:readvarstr()
			local propType = p:readu8()
			local enumId = 0
			if propType == 7 then
				enumId = p:readu16()
			elseif propType == 60 then
				p:skip(1)
			end
			local prop = { propName, propType, enumId }
			table.insert(class.properties, prop)
			table.insert(properties, prop)
		end

		p:skip(2)

		for _ = 1, p:readvarint() do
			local event = p:readvarstr()
			local args = {}
			for _ = 1, p:readvarint() do
				table.insert(args, { p:readu8(), p:readu16() })
			end
			table.insert(events, { name = event, arguments = args })
		end

		table.insert(classes, class)
	end

	table.insert(properties, { "Parent", 0x1C, 0 })

	for _ = 1, p:readvarint() do
		table.insert(contentPrefixes, p:readvarstr())
	end
	for _ = 1, p:readvarint() do
		table.insert(optimizedStrings, p:readvarstr())
	end
end

function schema.data(data: buffer)
	local out = {}
	if buffer.readu8(data, 0) ~= 0xC3 then
		return out
	end

	pcall(function()
		local p = Reader.new(data, 1)
		local size = buffer.len(data)
		local len = size - 2
		while p.offset < size do
			local id = p:readu8()
			local pd = packetDecoder[id]
			if pd then
				local fields, ref = pd.read(p, len)
				table.insert(out, {
					id = id,
					name = pd.name,
					key = pd.key and pd.key(fields),
					ref = ref,
					fields = fields,
				})
			elseif id ~= 0x00 then
				break
			end
		end
	end)

	return out
end

function schema.isr(data: buffer) -- Instance State Replication
	if buffer.readu8(data, 0) ~= 0xA1 then
		return nil
	end

	local p = Reader.new(data, 1)
	local out = {
		tick = p:readu32(),
		nrecords = p:readu32(),
		ack = p:readu32(),
		flags = p:readu32(),
		records = {},
	}

	for _ = 1, out.nrecords do
		if p:readu8() ~= 1 then
			continue
		end

		local objectId = p:readu32()
		local class = classes[p:readu16() + 1]
		local nmembers = p:readu16()
		local lmask = p:readu32()
		local hmask = p:readu32()
		local nbody = p:readu16()
		if not class then -- misread? nbody=0
			continue
		end

		local body = buffer.create(nbody)
		buffer.copy(body, 0, data, p.offset, nbody)
		p:skip(nbody)

		local record = {
			object = instresolve(objectId) or objectId,
			class = class,
			nmembers = nmembers,
			lmask = lmask,
			hmask = hmask,
			body = body,
			props = {},
		}

		local r = Reader.new(body)
		for bit = 0, 63 do
			local mask = bit < 32 and lmask or hmask
			local pos = bit % 32

			if bit32.band(mask, bit32.lshift(1, pos)) ~= 0 then
				local prop = class.properties[bit + 1]
				local ok, value = pcall(typedValue[prop[2]], r, prop[3])
				if not ok then
					break
				end
				table.insert(record.props, { name = prop[1], type = prop[2], value = value })
			end
		end

		table.insert(out.records, record)
	end

	return out
end

schema.instbind = instbind
schema.instunbind = instunbind
schema.instresolve = instresolve
schema.Reader = Reader -- :P
schema.typedValue = typedValue -- :P
schema.instanceMap = (nil :: any) :: {[number]: Instance}

return schema
