--!strict
--!optimize 2

local impl = require("./impl")

local function buffer_clone(b: buffer): buffer
	local c = buffer.create(buffer.len(b))
	buffer.copy(c, 0, b)
	return c
end

local function tohex(buf: buffer): string
    local result = table.create(buffer.len(buf))

    for i = 0, buffer.len(buf) - 1 do
        result[i + 1] = string.format("%02X", buffer.readu8(buf, i))
    end

    return table.concat(result)
end

--print("waiting on probschema")
local probschema
local sconn; sconn = impl.net_onrecv(function(x: impl.Packet)
	local b = x:GetData()
	local packetid = buffer.readu8(b, 0)
	local small = buffer.create(math.min(buffer.len(b), 32))
	buffer.copy(small, 0, b, 0, buffer.len(small))
	print(`recv 0x{string.format("%02X", packetid)} ({buffer.len(b)} bytes): {tohex(small)}`)
	if buffer.len(b) >= 4096 then
		probschema = buffer_clone(b)
		sconn:Disconnect()
	end
end)
repeat task.wait() until probschema
----print("i got it")

local schema = require("./schema")
schema.zstddecompress = impl.zstddecompress
schema.load(probschema)

local warn = getfenv().warn or print -- fu***fucking lsp

export type Handler = (...any) -> ()
export type Direction = "send" | "recv"

local netso = { ChannelId = impl.ChannelId }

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

local function signal(name: string | number, ...: any)
	local list = handlers[name]
	if not list then
		return
	end
	for _, h in table.clone(list) do
		local ok, err = (pcall :: any)(h, ...)
		if not ok then
			warn(`[netso] {name} handler error: {err}`)
		end
	end
end

local Packet = {}
Packet.__index = Packet

local function newPacket(raw: any, direction: Direction): any
	return setmetatable({ raw = raw, Direction = direction }, Packet)
end

function Packet:Block() self.raw:Block() end
function Packet:GetData(): buffer return self.raw:GetData() end
function Packet:SetData(data: buffer) self.raw:SetData(data) end
function Packet:GetChannel(): any return self.raw:GetChannel() end
function Packet:SetChannel(channel: any) self.raw:SetChannel(channel) end

function Packet:Forward(channel: any)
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

local function onPacket(direction: Direction, raw: any)
	local packet = newPacket(raw, direction)
	signal(if direction == "send" then "packetSend" else "packetRecv", packet)

	if listening == 0 then
		return
	end
	local data: buffer = raw:GetData()
	local length: number = buffer.len(data)
	if length == 0 then
		return
	end

	local packetId = buffer.readu8(data, 0)
	if packetId == 0xC3 then -- DATA
		for _, sub in schema.data(data) do
			local args = sub.Fields
			-- TODO: ???
			signal(sub.Id, packet, table.unpack(args, 1, args.n))
			signal(sub.Name, packet, table.unpack(args, 1, args.n))
			if sub.Key ~= nil then
				signal(`{sub.Name}:{sub.Key}`, packet, table.unpack(args, 1, args.n))
			end
		end
	elseif packetId == 0x97 then -- NEWSCHEMA
		schema.load(data)
	end
end

table.insert(conns, impl.net_onsend(function(raw: any) onPacket("send", raw) end))
table.insert(conns, impl.net_onrecv(function(raw: any) onPacket("recv", raw) end))

function netso:send(data: buffer, channel: any) impl.net_send(data, channel) end
function netso:recv(data: buffer, channel: any) impl.net_receive(data, channel) end

function netso:quit()
	for _, v in conns do v:Disconnect() end
	table.clear(handlers)
	listening = 0
end

getgenv().netso = netso
return netso
