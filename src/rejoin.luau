local ts = game:GetService("TeleportService")
if #game.Players:GetPlayers() <= 1 then
	game.Players.LocalPlayer:Kick("\nRejoining...")
	task.wait()
	ts:Teleport(game.PlaceId, game.Players.LocalPlayer)
else
	ts:TeleportToPlaceInstance(game.PlaceId, game.JobId, game.Players.LocalPlayer)
end
