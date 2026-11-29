--!strict
--!optimize 2

-- ??
export type ChannelId = { Name: string } & any

export type Packet = {
	raw: any,

	GetData: (self: Packet) -> buffer,
	SetData: (self: Packet, data: buffer) -> (),

	GetChannel: (self: Packet) -> ChannelId,
	SetChannel: (self: Packet, chan: ChannelId) -> (),
}

local Packet = {}
Packet.__index = Packet

function newPacket(raw: any): Packet
	return setmetatable({ raw = raw }, Packet) :: any
end

local impl = {}

local getexecutorname = getfenv().getexecutorname
local ename = getexecutorname and getexecutorname()

if ename == "Volt" then
	local e = getfenv() -- lowk have to do this cuz of --!strict
	local net = e.net
	local zstddecompress = e.zstddecompress
	assert(net and net.is_available(), "Net Library is missing or unavailable. Update your Volt or enable Net Library in settings.")

	function Packet:Block(): () self.raw:Block() end
	function Packet:GetData(): buffer return self.raw:GetData() end
	function Packet:SetData(data: buffer): () self.raw:SetData() end
	function Packet:GetChannel(): ChannelId return self.raw:GetChannel() end
	function Packet:SetChannel(chan: ChannelId): () self.raw:SetChannel(chan) end
	
	function impl.net_send(data: buffer, chan: ChannelId) net.send(data, chan) end
	function impl.net_receive(data: buffer, chan: ChannelId) net.receive(data, chan) end
	function impl.net_onsend(f) return net.on_send:Connect(function(raw) f(newPacket(raw)) end) end
	function impl.net_onrecv(f) return net.on_receive:Connect(function(raw) f(newPacket(raw)) end) end

	if zstddecompress then
		impl.zstddecompress = zstddecompress
	end

	impl.ChannelId = e.Channelid

else
	error(`Your executor ({ename}) either doesn't have a networking library or it is not supported by netso. If you're a developer and want support for your executor, open an issue or PR at https://github.com/felixsidzed/netso`, 2)
end

if not impl.zstddecompress then
	-- ultra detected 😳😳😳
	function impl.zstddecompress(buf: buffer)
		return getfenv().game:GetService("EncodingService"):DecompressBuffer(buffer.fromstring(buf))
	end
end

return impl
