local _, ns = ...
local M = ns.RegisterModule("Threat", {})

local ATLAS = "UI-HUD-Nameplates-Aggro-Flare"
local TEXTURE = "Interface\\Buttons\\WHITE8X8"
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local EARLY_THRESHOLD = 70
local MARKER_SIZE, MARKER_GAP = 10, 5
ns.THREAT_EARLY_THRESHOLD = EARLY_THRESHOLD

local function RGB(hex)
	return { ns.HexToRGB("ff" .. hex) }
end

-- Each palette increases in brightness from early/secure to close to danger.
local PALETTES = {
	classic = {
		early = RGB("AE8835"), close = RGB("F38F49"), danger = RGB("FF94A0"), secure = RGB("5A9A81"),
	},
	bright = {
		early = RGB("3D98CD"), close = RGB("FFB334"), danger = RGB("FFB1C0"), secure = RGB("4AAA9C"),
	},
	ice = {
		early = RGB("757CCE"), close = RGB("5BBFF3"), danger = RGB("FFA9E2"), secure = RGB("5BA393"),
	},
	light = {
		early = RGB("909090"), close = RGB("CBCBCB"), danger = RGB("FFFFFF"), secure = RGB("909090"),
	},
}
local TANK_SIGNALS = { [0] = "danger", [1] = "danger", [2] = "close", [3] = "secure" }
local OTHER_SIGNALS = { [1] = "close", [2] = "danger", [3] = "danger" }
local SIGNAL_ALPHA = { early = 0.76, secure = 0.76, close = 0.9, danger = 1 }
local PULSE_SIGNALS = { early = true, close = true }
local displays = setmetatable({}, { __mode = "k" })

local function NewBar(parent)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetStatusBarTexture(TEXTURE)
	bar:EnableMouse(false)
	return bar
end

local function CreateWave(parent, anchor)
	local bar = NewBar(parent)
	bar.fpRole = "threat"
	bar:SetFrameLevel(parent:GetFrameLevel())
	bar:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT")
	bar:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT")
	local fill = bar:GetStatusBarTexture()
	local atlas = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(ATLAS)
	if atlas then
		fill:SetAtlas(ATLAS)
		fill:SetBlendMode("ADD")
		bar.fpHasFlare = true
	end
	local pulse = bar:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local fade = pulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.78)
	fade:SetDuration(0.7)
	fade:SetSmoothing("IN_OUT")
	bar.fpPulse = pulse
	return bar
end

local function SetPulse(bar, enabled)
	if enabled and not bar.fpPulse:IsPlaying() then
		bar.fpPulse:Play()
	elseif not enabled and bar.fpPulse:IsPlaying() then
		bar.fpPulse:Stop()
		bar:SetAlpha(1)
	end
end

local function MaskCircle(parent, texture, region)
	local mask = parent:CreateMaskTexture()
	mask:SetAllPoints(region)
	mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	texture:AddMaskTexture(mask)
end

local function CreateMarkerFill(parent)
	local marker = NewBar(parent)
	marker:SetSize(MARKER_SIZE, MARKER_SIZE)
	local fill = marker:GetStatusBarTexture()
	fill:SetDrawLayer("ARTWORK")
	MaskCircle(marker, fill, marker)
	return marker
end

local function CreateMarker(parent)
	local marker = CreateMarkerFill(parent)
	marker.fpRole = "threatMarker"
	local rim = marker:CreateTexture(nil, "BACKGROUND")
	rim:SetPoint("CENTER")
	rim:SetSize(MARKER_SIZE + 2, MARKER_SIZE + 2)
	rim:SetColorTexture(0.52, 0.49, 0.44, 0.95)
	MaskCircle(marker, rim, rim)
	local center = marker:CreateTexture(nil, "BORDER")
	center:SetAllPoints(marker)
	center:SetColorTexture(0.12, 0.11, 0.10, 0.95)
	MaskCircle(marker, center, center)
	return marker
end

-- Compare screen-space rectangles across differently scaled nameplate regions.
-- Restricted coordinates can still be used by the game's own anchors.
local function ScreenRect(frame)
	local hasRect, x, y, width, height = pcall(frame.GetRect, frame)
	local hasScale, scale = pcall(frame.GetEffectiveScale, frame)
	if not hasRect or not hasScale or ns.IsSecret(x) or ns.IsSecret(y)
		or ns.IsSecret(width) or ns.IsSecret(height) or ns.IsSecret(scale) then
		return nil, nil, nil, nil, true
	end
	if x and y and width and height and scale then
		return x * scale, y * scale, (x + width) * scale, (y + height) * scale
	end
end

local function AvailableFrame(region)
	return type(region) == "table" and region.GetRect and region.IsVisible
		and not (region.IsForbidden and region:IsForbidden())
end

local function VisibleFrame(region)
	if AvailableFrame(region) then
		local visible = region:IsVisible()
		if ns.IsSecret(visible) or visible then
			return region
		end
	end
end

local function IncludeRegion(region, slot)
	if type(region) == "table" and region.IsForbidden and region:IsForbidden() then
		slot.restricted = true
		return
	end
	if not VisibleFrame(region) then
		return
	end
	local left, bottom, right, top, restricted = ScreenRect(region)
	if restricted then
		slot.restricted = true
	elseif left and right > left and top > bottom and bottom < slot.top and top > slot.bottom then
		if slot.left then
			slot.edge = math.min(slot.edge, left)
		else
			slot.edge = math.max(slot.edge, right)
		end
	end
end

local function IncludePlateIcons(unitFrame, slot)
	IncludeRegion(unitFrame.ClassificationFrame, slot)
	IncludeRegion(unitFrame.RaidTargetFrame, slot)
	IncludeRegion(unitFrame.PlayerLevelDiffFrame, slot)
	IncludeRegion(unitFrame.LevelFrame, slot)
	if ns.GetQuestMarker then
		IncludeRegion(ns.GetQuestMarker(unitFrame), slot)
	end
	local auras = unitFrame.AurasFrame
	if type(auras) == "table" then
		IncludeRegion(auras.BuffListFrame, slot)
		IncludeRegion(auras.DebuffListFrame, slot)
		IncludeRegion(auras.CrowdControlListFrame, slot)
		local loss = VisibleFrame(auras.LossOfControlFrame)
		if loss then
			IncludeRegion(loss.AuraItemFrame, slot)
		end
	end
	if ns.ForEachPlateAuraButton then
		ns.ForEachPlateAuraButton(unitFrame, IncludeRegion, slot)
	end
end

-- When the client withholds positions, attach outside the game's side row
-- without reading its geometry. Empty rows collapse to their native anchor.
local function MarkerSideAnchor(display, onLeft)
	local unitFrame = display.unitFrame
	if not unitFrame then
		return display.anchor
	end
	local auras = type(unitFrame.AurasFrame) == "table" and unitFrame.AurasFrame or {}
	if onLeft then
		return VisibleFrame(auras.BuffListFrame)
			or VisibleFrame(ns.GetQuestMarker and ns.GetQuestMarker(unitFrame))
			or VisibleFrame(unitFrame.ClassificationFrame)
			or VisibleFrame(unitFrame.RaidTargetFrame)
			or display.anchor
	end
	local loss = VisibleFrame(auras.LossOfControlFrame)
	return VisibleFrame(auras.CrowdControlListFrame)
		or VisibleFrame(loss and loss.AuraItemFrame)
		or VisibleFrame(unitFrame.PlayerLevelDiffFrame)
		or display.anchor
end

local function PlaceMarker(display)
	local marker, anchor = display.marker, display.anchor
	local onLeft = ns.Get("threat.markerSide") == "left"
	local left, bottom, right, top = ScreenRect(anchor)
	local hasScale, scale = pcall(marker.GetEffectiveScale, marker)
	local offset = MARKER_GAP
	if hasScale and not ns.IsSecret(scale) and left and scale and scale > 0 then
		local slot = display.slot or {}
		display.slot = slot
		local center, half = (bottom + top) / 2, (MARKER_SIZE + 2) * scale / 2
		slot.left, slot.bottom, slot.top = onLeft, center - half, center + half
		local edge = onLeft and left or right
		slot.edge, slot.restricted = edge, false
		if display.unitFrame then
			IncludePlateIcons(display.unitFrame, slot)
		elseif display.icons then
			for _, icon in ipairs(display.icons) do
				IncludeRegion(icon, slot)
			end
		end
		if slot.restricted then
			anchor = MarkerSideAnchor(display, onLeft)
		else
			offset = MARKER_GAP + math.floor(math.abs(slot.edge - edge) / scale + 0.5)
		end
	else
		anchor = MarkerSideAnchor(display, onLeft)
	end
	if marker.onLeft ~= onLeft or marker.offset ~= offset or not rawequal(marker.anchor, anchor) then
		marker.onLeft, marker.offset, marker.anchor = onLeft, offset, anchor
		marker:ClearAllPoints()
		if onLeft then
			marker:SetPoint("RIGHT", anchor, "LEFT", -offset, 0)
		else
			marker:SetPoint("LEFT", anchor, "RIGHT", offset, 0)
		end
	end
end

-- Icon rows can grow or disappear without changing threat. Track only plates
-- that have a spark, and move only the spark when the available space changes.
local placedMarkers, markerWatcher = {}, CreateFrame("Frame")
local elapsedSincePlacement = 0
local function RefreshMarkerPlacement(_, elapsed)
	elapsedSincePlacement = elapsedSincePlacement + elapsed
	if elapsedSincePlacement < 0.12 then
		return
	end
	elapsedSincePlacement = 0
	for display in pairs(placedMarkers) do
		PlaceMarker(display)
	end
end

local function TrackMarker(display, track)
	if track and not placedMarkers[display] then
		if not next(placedMarkers) then
			elapsedSincePlacement = 0
			markerWatcher:SetScript("OnUpdate", RefreshMarkerPlacement)
		end
		placedMarkers[display] = true
	elseif not track and placedMarkers[display] then
		placedMarkers[display] = nil
		if not next(placedMarkers) then
			markerWatcher:SetScript("OnUpdate", nil)
		end
	end
end

local function DrawSignal(bar, color, alpha, protectedPercent)
	bar:SetStatusBarColor(color[1], color[2], color[3], alpha)
	if ns.IsSecret(protectedPercent) then
		-- Let WoW draw protected values directly. The narrow transition makes
		-- the signal effectively full on crossing the threshold.
		bar:SetMinMaxValues(EARLY_THRESHOLD - 0.001, EARLY_THRESHOLD)
		bar:SetValue(protectedPercent)
	else
		bar:SetMinMaxValues(0, 100)
		bar:SetValue(100)
	end
end

local function DrawStatusLayer(layer, color, minimum, maximum, status)
	layer:SetStatusBarColor(color[1], color[2], color[3], 1)
	layer:SetMinMaxValues(minimum, maximum)
	layer:SetValue(status)
	layer:Show()
end

local function DrawMarker(marker, palette, tank, signal, protectedPercent, status)
	if ns.IsSecret(status) and type(status) ~= "nil" then
		-- Status is an integer. The engine fills the next colored layer at
		-- each boundary, so Lua never compares or branches on the value.
		if not marker.statusMiddle then
			marker.statusMiddle = CreateMarkerFill(marker)
			marker.statusMiddle:SetAllPoints(marker)
			marker.statusMiddle:SetFrameLevel(marker:GetFrameLevel() + 1)
			marker.statusTop = CreateMarkerFill(marker)
			marker.statusTop:SetAllPoints(marker)
			marker.statusTop:SetFrameLevel(marker:GetFrameLevel() + 2)
		end
		if tank then
			DrawSignal(marker, palette.danger, 1)
			DrawStatusLayer(marker.statusMiddle, palette.close, 1, 2, status)
			DrawStatusLayer(marker.statusTop, palette.secure, 2, 3, status)
		else
			if signal then
				DrawSignal(marker, palette.early, SIGNAL_ALPHA.early, protectedPercent)
			else
				marker:SetMinMaxValues(0, 100)
				marker:SetValue(0)
			end
			DrawStatusLayer(marker.statusMiddle, palette.close, 0, 1, status)
			DrawStatusLayer(marker.statusTop, palette.danger, 1, 2, status)
		end
	else
		if marker.statusMiddle then
			marker.statusMiddle:Hide()
			marker.statusTop:Hide()
		end
		if signal then
			DrawSignal(marker, palette[signal], SIGNAL_ALPHA[signal], protectedPercent)
		else
			marker:SetMinMaxValues(0, 100)
			marker:SetValue(0)
		end
	end
	marker:Show()
end

function ns.ThreatIsTank()
	local mode = ns.Get("threat.role")
	if mode ~= "auto" then
		return mode == "tank"
	end
	local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned("player")
	return not ns.IsSecret(role) and role == "TANK"
end

local function ChooseSignal(tank, status, scaled)
	if tank then
		return TANK_SIGNALS[status]
	end
	local signal = OTHER_SIGNALS[status]
	if signal then
		return signal
	end
	if ns.IsSecret(scaled) and type(scaled) ~= "nil" then
		return "early", scaled
	end
	if type(scaled) == "number" and scaled >= EARLY_THRESHOLD then
		return "early"
	end
end

function ns.DrawThreatDisplay(display, enabled, tank, status, scaled, active)
	local signal, protectedPercent
	local statusIsSecret = ns.IsSecret(status)
	local protectedStatus = statusIsSecret and type(status) ~= "nil"
	if enabled then
		local readableStatus
		if not statusIsSecret then
			readableStatus = status
		end
		signal, protectedPercent = ChooseSignal(tank, readableStatus, scaled)
	end
	local style = ns.Get("threat.style")
	local palette = PALETTES[ns.Get("threat.palette")] or PALETTES.classic
	local showWave = signal and style ~= "marker"
	local showMarker = enabled and (signal or protectedStatus or active) and (style == "marker" or style == "both")
	if showWave then
		local wave = display.wave or CreateWave(display.parent, display.anchor)
		display.wave = wave
		local height = ns.Get("threat.waveHeight")
		wave:SetHeight(wave.fpHasFlare and height or math.max(1, math.floor(height / 5 + 0.5)))
		DrawSignal(wave, palette[signal], SIGNAL_ALPHA[signal], protectedPercent)
		wave:Show()
		SetPulse(wave, PULSE_SIGNALS[signal] and ns.Get("threat.warnPulse"))
	elseif display.wave then
		SetPulse(display.wave, false)
		display.wave:Hide()
	end
	if showMarker then
		display.marker = display.marker or CreateMarker(display.parent)
		PlaceMarker(display)
		DrawMarker(display.marker, palette, tank, signal, protectedPercent, status)
	elseif display.marker then
		display.marker:Hide()
	end
	if display.unitFrame then
		TrackMarker(display, showMarker)
	end
end

local function UseThreatValue(current, fallback)
	if type(fallback) ~= "nil" and (type(current) == "nil" or ns.IsSecret(current) and not ns.IsSecret(fallback)) then
		return fallback
	end
	return current
end

local function ReadThreat(unit, tank)
	local status, scaled
	if not tank and UnitDetailedThreatSituation then
		local _, detailed, percent = UnitDetailedThreatSituation("player", unit)
		status, scaled = detailed, percent
	end
	-- The coarser status can be available even when the percentage is protected.
	if UnitThreatSituation and (ns.IsSecret(status) or type(status) == "nil") then
		status = UseThreatValue(status, UnitThreatSituation("player", unit))
	end
	return status, scaled
end

local THREAT_ALIASES = { "target", "focus" }
local function PlateThreat(unit, tank)
	local status, scaled = ReadThreat(unit, tank)
	for _, alias in ipairs(THREAT_ALIASES) do
		if not ns.IsSecret(status) and type(status) ~= "nil"
			and (tank or not ns.IsSecret(scaled) and type(scaled) ~= "nil") then
			break
		end
		if ns.SafeBool(UnitIsUnit(unit, alias)) then
			local aliasStatus, aliasPercent = ReadThreat(alias, tank)
			status = UseThreatValue(status, aliasStatus)
			scaled = UseThreatValue(scaled, aliasPercent)
		end
	end
	return status, scaled
end

local function Update(unit, unitFrame)
	local display = displays[unitFrame]
	local anchor = unitFrame.HealthBarsContainer
	if not anchor or not ns.Get("threat.warn") or not (IsInGroup and IsInGroup())
		or ns.GetUnitKind(unit) ~= "enemyNpc" or ns.Get("plates.enemies") == false then
		if display then
			ns.DrawThreatDisplay(display, false)
		end
		return
	end

	local tank = ns.ThreatIsTank()
	local status, scaled = PlateThreat(unit, tank)
	if tank and UnitThreatLeadSituation and not ns.IsSecret(status) and status == 3 then
		local lead = UnitThreatLeadSituation("player", unit)
		if not ns.IsSecret(lead) and lead and lead > 0 then
			status = 2
		end
	end
	if not display then
		display = { parent = unitFrame, anchor = anchor, unitFrame = unitFrame }
		displays[unitFrame] = display
	end
	local active = type(status) ~= "nil" or ns.SafeBool(UnitAffectingCombat(unit))
	ns.DrawThreatDisplay(display, true, tank, status, scaled, active)
end

local function UpdateAll()
	ns.ForEachPlate(Update)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, unit)
	if event ~= "UNIT_THREAT_SITUATION_UPDATE" or unit == "player" then
		UpdateAll()
	end
	if event == "PLAYER_ROLES_ASSIGNED" and ns.OnSettingsRefreshed then
		ns.OnSettingsRefreshed()
	end
end)

function M:OnInit()
	ns.RegisterUnitEvent("UNIT_THREAT_LIST_UPDATE")
	ns.RegisterUnitEvent("UNIT_THREAT_SITUATION_UPDATE")
	ns.RegisterUnitEvent("UNIT_FACTION")
	ns.RegisterUnitEvent("UNIT_FLAGS")
	for _, event in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
		"PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UNIT_THREAT_SITUATION_UPDATE" }) do
		pcall(events.RegisterEvent, events, event)
	end
end

function M:OnPlateAdded(unit, unitFrame)
	Update(unit, unitFrame)
end

function M:OnPlateRemoved(_, unitFrame)
	local display = displays[unitFrame]
	if display then
		ns.DrawThreatDisplay(display, false)
	end
end

function M:OnUnitEvent(event, unit, unitFrame)
	if event == "UNIT_THREAT_LIST_UPDATE" or event == "UNIT_THREAT_SITUATION_UPDATE" or event == "UNIT_FACTION" or event == "UNIT_FLAGS" then
		Update(unit, unitFrame)
	end
end

function M:Apply(key)
	if not key or key:find("^threat%.") or key == "plates.enemies" then
		UpdateAll()
	end
end
