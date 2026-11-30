--!strict
--!optimize 2

local e = getfenv()
local task = assert(e.task)
local warn = e.warn or print
local getgenv = e.getgenv or getfenv

local impl = require("./impl")

type ChannelId = impl.ChannelId
export type Handler = (...any) -> ()
export type Direction = "send" | "recv"

local g = getgenv().netso
local netso = {
	ChannelId = impl.ChannelId,
	channelFilter = {},--{"Data", "DataUnreliable", "DataImmediate", "Isr"},

	detached = if g and g.detached ~= nil then g.detached else false,
	verbose = if g and g.verbose ~= nil then g.verbose else true,
	capture = if g and g.capture ~= nil then g.capture else false
}

local function buffer_clone(b: buffer): buffer
	local c = buffer.create(buffer.len(b))
	buffer.copy(c, 0, b)
	return c
end

local function log(ty: string, msg: string)
	if netso.verbose then
		msg = `[netso] {msg}`
		-- cant logservice cuz of output redirection shit
		if ty == "output" then print(msg)
		elseif ty == "warning" then warn(msg)
		elseif ty == "error" then task.spawn(error, msg)
		end
	end
end

local function tohex(buf: buffer)
	local n = buffer.len(buf)
	local s = table.create(n)
	for i=1,n do
		s[i] = string.format("%02x", buffer.readu8(buf, i-1))
	end
	return table.concat(s)
end

local captureSeq = 0
local captureStart = os.clock()
local captureLines: {string} = table.create(1024)
local captureHash = e.crypt.hash(tostring(tick()), "blake2b"):sub(1, 8)

local captureFile = `capture_{captureHash}`
--e.writefile(captureFile, "")

local function flushCapture()
	if #captureLines == 0 then
		return
	end
	local s = table.concat(captureLines)
	table.clear(captureLines)
	e.appendfile(captureFile, s)
end

local thFlushCaptures = task.spawn(function()
	while task.wait() do
		flushCapture()
	end
end)

-- TODO: support capturing processed packets
local function capture(direction: Direction, raw: impl.Packet)
	if not netso.capture then
		return
	end
	captureLines[#captureLines + 1] = `#{captureSeq} @ {os.clock() - captureStart}s ({direction}) on {raw:GetChannel().Name}: {tohex(raw:GetData())}\n`
	captureSeq += 1
end
local capturePacketSendConn
local capturePacketRecvConn
local function connectCapturing()
	capturePacketSendConn = impl.net_onsend(function(raw: impl.Packet) capture("send", raw) end)
	capturePacketRecvConn = impl.net_onrecv(function(raw: impl.Packet) capture("recv", raw) end)
end
connectCapturing()

local function disconnectCapturing()
	if capturePacketSendConn then capturePacketSendConn:Disconnect() end
	if capturePacketRecvConn then capturePacketRecvConn:Disconnect() end
end

log("output", "Waitng on schema...")
local probschema
local schemaConn; schemaConn = impl.net_onrecv(function(x: impl.Packet)
	local b = x:GetData()
	local packetId = buffer.readu8(b, 0)
	if packetId == 0x97 then
		probschema = buffer_clone(b)
		schemaConn:Disconnect()
	else
		log("warning", `Received unexpected packet ID ({packetId}) while waiting on schema`)
	end
end)

local elapsed = 0
repeat
	elapsed += task.wait()
	if elapsed >= 3 then
		schemaConn:Disconnect()
		disconnectCapturing()
		task.cancel(thFlushCaptures)
		flushCapture()
		log("error", "Failed to receive schema. Please rejoin")
		return
	end
until probschema

local schema = require("./schema")
schema.zstddecompress = impl.zstddecompress
schema.load(probschema)

netso.schema = schema
if netso.capture then
	task.spawn(e.writefile, `schema_{captureHash}.json`, (game:GetService("HttpService") :: HttpService):JSONEncodeAsync({
		enums = schema.enums,
		events = schema.events,
		classes = schema.classes,
		properties = schema.properties,
	}))
end

local conns: {any} = {}
local listening: number = 0
local handlers: {[string | number]: {Handler}} = {}

function netso:on(name: string | number, handler: Handler)
	local list = handlers[name]
	if not list then
		list = {}
		handlers[name] = list
	end
	table.insert(list, handler)
	local isdata = name ~= "packetSend" and name ~= "packetRecv"
	if isdata then listening += 1 end

	local connected = true
	return {
		Disconnect = function()
			if not connected then
				return
			end
			connected = false
			local i = table.find(list, handler)
			if i then table.remove(list, i) end
			if isdata then listening -= 1 end
		end,
	}
end

local signalThread
local signalThreadTasks = {}
local function signalThreadFunc()
	while task.wait() do
		if #signalThreadTasks == 0 then
			continue
		end
		local task = assert(table.remove(signalThreadTasks))
		local list = handlers[task.name]

		for i, h in list do
			local ok, err = (pcall :: any)(h, table.unpack(task.args :: any, 1, task.args.n))
			if not ok then
				log("error", `Error in handler #{i} of "{task.name}": {err}`)
			end
		end
	end
end

local function signal(name: string | number, ...: any)
	local va = table.pack(...)

	local list = handlers[name]
	if not list then
		return
	end
	if netso.detached then
		va[1] = va[1]:PhonyClone()
		if not signalThread then
			signalThread = task.spawn(signalThreadFunc)
		end
		table.insert(signalThreadTasks, {name=name, args=va})
	else
		for i, h in list do
			local ok, err = (pcall :: any)(h, table.unpack(va, 1, va.n))
			if not ok then
				log("error", `Error in handler #{i} of "{name}": {err}`)
			end
		end
	end
end

local Packet = {}
Packet.__index = Packet

local function newPacket(raw: any, direction: Direction): any
	return setmetatable({ raw = raw, Direction = direction }, Packet)
end
do
	function Packet:Block() self.raw:Block() end
	function Packet:GetData(): buffer return self.raw:GetData() end
	function Packet:SetData(data: buffer) self.raw:SetData(data) end
	function Packet:GetChannel(): impl.ChannelId return self.raw:GetChannel() end
	function Packet:SetChannel(channel: impl.ChannelId) self.raw:SetChannel(channel) end

	function Packet:Forward(channel: impl.ChannelId)
		local data = buffer_clone(self.raw:GetData())
		if self.Direction == "send" then
			impl.net_send(data, channel)
		else
			impl.net_receive(data, channel)
		end
	end

	function Packet:Snapshot()
		return table.freeze({
			Data = buffer_clone(self.raw:GetData()),
			Channel = self.raw:GetChannel(),
			Direction = self.Direction,
		})
	end

	-- gulp
	function Packet:PhonyClone()
		local chan = self.raw:GetChannel()
		local data = buffer_clone(self.raw:GetData())
		return {
			raw = self.raw,
			Direction = self.Direction,

			Block = function(self) end,
			GetData = function(self) return data end,
			SetData = function(self, ndata: buffer) data = ndata end,
			GetChannel = function(self) return chan end,
			SetChannel = function(self, channel: impl.ChannelId) chan = channel end,
			Snapshot = function() return table.freeze({ Data = data, Channel = chan, Direction = self.Direction }) end,

			-- phony:Forward(phony:GetChannel()) to replay
			Forward = function(channel: impl.ChannelId)
				if self.Direction == "send" then
					impl.net_send(data, channel)
				else
					impl.net_receive(data, channel)
				end
			end
		}
	end
end

local function onPacket(direction: Direction, raw: impl.Packet)
	local packet = newPacket(raw, direction)
	signal(if direction == "send" then "packetSend" else "packetRecv", packet)

	if listening == 0 then
		return
	end

	local data: buffer = raw:GetData()
	local chan: ChannelId = raw:GetChannel()
	local length: number = buffer.len(data)

	local filter = netso.channelFilter
	if length == 0 or (#filter > 0 and not table.find(filter, chan.Name)) then
		return
	end

	local packetId = buffer.readu8(data, 0)

	if chan == impl.ChannelId.Isr and packetId == 0xA1 then -- ISR
		local parsed = schema.isr(data)
		signal("isr", packet, parsed.tick, bit32.bnot(parsed.ack), parsed.flags, parsed.records)

	elseif packetId == 0xC3 then -- DATA
		for _, sub in schema.data(data) do
			local args = sub.fields
			signal(sub.id, packet, table.unpack(args, 1, args.n))
			signal(sub.name, packet, table.unpack(args, 1, args.n))
			if sub.key ~= nil then
				signal(`{sub.name}:{sub.key}`, packet, table.unpack(args, 1, args.n))
			end
		end

	elseif packetId == 0x97 then -- NEWSCHEMA
		schema.load(data)

	else
		log("output", `Received unhandled packet ID ({packetId})`)
	end
end
table.insert(conns, impl.net_onsend(function(raw: any) onPacket("send", raw) end))
table.insert(conns, impl.net_onrecv(function(raw: any) onPacket("recv", raw) end))

function netso:send(data: buffer, channel: any) impl.net_send(data, channel) end
function netso:recv(data: buffer, channel: any) impl.net_receive(data, channel) end

function netso:quit()
	getgenv().netso = nil
	log("output", "Quitting")

	listening = 0
	table.clear(handlers)
	for _, v in conns do v:Disconnect() end
	if signalThread then task.cancel(signalThread) end

	flushCapture()
	task.cancel(thFlushCaptures)
end

function netso:clear()
	log("output", "Clearing")

	listening = 0
	table.clear(handlers)
	if signalThread then task.cancel(signalThread); signalThread = nil end
end

function netso:setCapture(v: boolean)
	local old = netso.capture
	if v and not old then
		connectCapturing()
	elseif not v and old then
		disconnectCapturing()
	end
	netso.capture = v
end

log("output", "Finished")
getgenv().netso = netso
return netso
