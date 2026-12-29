----------------------------------------------------------------
-- Civ V UI Scale mod: world anchors (city banners, yield icons, city screen plot buttons,
-- garrison flags, ...) in the strategic (2D) view, Windows.
-- The DLL patches the game's in-game UI files to include this file and to position their
-- anchors through the UIScaleSet* functions below; see native/src/optionspatch.cpp.
--
-- In this view the engine projects world anchors to *real* pixels, P = a + z * world, while
-- the UI works in virtual units, so an anchor shows up at scale * P (or not at all once P is
-- outside the virtual screen). Three empty anchors at known plots, in CityBannerManager's
-- context (the only one with Controls.UIScaleRefs), give a and z of the 2D camera. They are
-- sent to all contexts, which move each anchor to the world position that projects to
-- P / scale. The engine does not wrap anchors around the world either, so the map copy
-- nearest to the screen centre is used. The 3D view gets the original positions back.
----------------------------------------------------------------
local g_anchors = setmetatable({}, { __mode = "k" });   -- anchor -> its real position
local g_cam = nil;                                      -- camera while correcting

local function Place(anchor, p)
	local c = g_cam;
	local px, py = c.ax + (p.x - c.wx) * c.zx, c.ay + (p.y - c.wy) * c.zy;
	local x = px;
	if c.wrap then
		x = px - c.wrap * math.floor((px - c.w / 2) / c.wrap + 0.5);
	end
	local off = x < -c.w or x > 2 * c.w or py < -c.h or py > 2 * c.h;
	if off and p.off then return; end
	p.off = off;
	anchor:SetWorldPosition({
		x = p.x + (x / c.scale - px) / c.zx,
		y = p.y + (py / c.scale - py) / c.zy,
		z = p.z });
end

local function Restore(anchor, p)
	p.off = nil;
	if p.gx then
		anchor:SetHexPosition(p.gx, p.gy);
	else
		anchor:SetWorldPositionVal(p.x, p.y, p.z);
	end
end

local function Track(anchor, x, y, z, gx, gy)
	local p = g_anchors[anchor];
	if p == nil then
		p = {};
		g_anchors[anchor] = p;
	end
	p.x, p.y, p.z, p.gx, p.gy, p.off = x, y, z, gx, gy, nil;
	if g_cam then Place(anchor, p); else Restore(anchor, p); end
end

function UIScaleSetWorldPosition(anchor, v)
	Track(anchor, v.x, v.y, v.z);
end

function UIScaleSetWorldPositionVal(anchor, x, y, z)
	Track(anchor, x, y, z);
end

function UIScaleSetHexPosition(anchor, gridX, gridY)
	local v = HexToWorld(ToHexFromGrid(Vector2(gridX, gridY)));
	Track(anchor, v.x, v.y, v.z, gridX, gridY);
end

-- ReleaseChild destroys the anchor at once, but the weak table keeps its key until the next
-- garbage collection: moving it in between would crash the game.
function UIScaleReleaseChild(parent, child)
	if child ~= nil then g_anchors[child] = nil; end
	parent:ReleaseChild(child);
end

LuaEvents.UIScaleCamera.Add(function(cam)
	if cam == nil and g_cam == nil then return; end
	g_cam = cam;
	for anchor, p in pairs(g_anchors) do
		if cam then Place(anchor, p); else Restore(anchor, p); end
	end
end);

----------------------------------------------------------------
-- Camera measurement (CityBannerManager's context only)
----------------------------------------------------------------
if Controls.UIScaleRefs ~= nil and UIScale ~= nil and UIScale.IsActive() then
	local g_refs, g_worldWidth, g_frames, g_zx, g_zy, g_failed = nil, nil, 0, nil, nil, false;

	local function PlotToWorld(x, y)
		return HexToWorld(ToHexFromGrid(Vector2(x, y)));
	end

	local function NewRef(x, y)
		local ref = {};
		ContextPtr:BuildInstanceForControl("UIScaleRef", ref, Controls.UIScaleRefs);
		ref.World = PlotToWorld(x, y);
		ref.Anchor:SetWorldPosition(ref.World);
		return ref;
	end

	local function BuildRefs()
		local w, h = Map.GetGridSize();
		g_refs = { NewRef(0, 0), NewRef(math.floor(w / 2), 0), NewRef(0, 2 * math.floor((h - 1) / 2)) };
		if Map.IsWrapX() then
			g_worldWidth = (PlotToWorld(1, 0).x - PlotToWorld(0, 0).x) * w;
		end
	end

	local function Stop()
		g_frames, g_zx = 0, nil;
		if g_cam then LuaEvents.UIScaleCamera(nil); end
	end

	local function Update()
		local scale = UIScale.Get();
		if not InStrategicView() or scale <= 0 or scale == 1 then
			Stop();
			return;
		end
		if g_refs == nil then BuildRefs(); end
		g_frames = g_frames + 1;
		if g_frames < 4 then return; end   -- the references still hold the 3D projection

		local o, right, up = g_refs[1], g_refs[2], g_refs[3];
		local ax, ay = o.Anchor:GetOffsetVal();
		local bx = right.Anchor:GetOffsetVal();
		local _, cy = up.Anchor:GetOffsetVal();
		local zx = (bx - ax) / (right.World.x - o.World.x);
		local zy = (cy - ay) / (up.World.y - o.World.y);
		if zx <= 0 or zy == 0 then return; end
		-- offsets are whole pixels: ignore rounding noise so anchors do not jitter while panning
		if g_zx == nil or math.abs(zx / g_zx - 1) > 0.0008 or math.abs(zy / g_zy - 1) > 0.0008 then
			g_zx, g_zy = zx, zy;
		end
		local w, h = UIScale.GetRealSize();
		LuaEvents.UIScaleCamera({ scale = scale, w = w, h = h, ax = ax, ay = ay, zx = g_zx, zy = g_zy,
			wx = o.World.x, wy = o.World.y, wrap = g_worldWidth and g_worldWidth * g_zx });
	end

	Events.LocalMachineAppUpdate.Add(function()
		if g_failed then return; end
		local ok, err = pcall(Update);
		if not ok then
			g_failed = true;
			print("[UIScale] strategic view: " .. tostring(err));
			pcall(Stop);
		end
	end);
	Events.StrategicViewStateChanged.Add(function(bStrategicView)
		if not bStrategicView then pcall(Stop); end
	end);
end
