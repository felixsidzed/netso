local netso = getgenv().netso -- after running netso

netso.detached = false -- runs handlers on a separate thread, disables packet modification
netso.verbose = true -- print logs
netso.channelFilter = {"Data", "DataUnreliable", "DataImmediate"} -- only call handlers if the packet is on these channels

-- TODO: document all avail channelids
print(netso.ChannelId.DataUnreliable)

-- TODO: document all avail handlers
netso:on("packetRecv", function(packet) -- "packetSend"
	packet:Forward(netso.Channels[1])
	packet:Snapshot()
	packet:GetData()
	packet:SetData()
	packet:GetChannel()
	packet:SetChannel()
	packet:PhonyClone() -- returns a read only copy with all the methods and shit -- alternative to packet:Snapshot
end)

netso:on("event", function(...)
	print(...)
end)
