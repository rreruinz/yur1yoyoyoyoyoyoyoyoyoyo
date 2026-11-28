-- Auth.lua  (key + account creation page, then login page; runs BEFORE Welcome.lua)
-- ASCII only, conservative syntax (no += and no continue).
--
-- One small square window: a title strip (yur1 / date on the left, the account name on the right), a two-tab
-- switch (login | register) and two columns of fields.
-- The register and login pages have NO action buttons: press Enter in the last field to submit.
-- The selected tab has a light red gradient.
-- Three pages in one window:
--   REGISTER page account (username, password, confirm password) on the left, the license key on the right -> "register"
--                 Press Enter on the license key field. The server checks the key (it must exist, be unused
--                 and not revoked), makes the account and marks the key as used. Then the window goes to the
--                 LOGIN page.
--   LOGIN page    Username + Password + "remember me" -> "login" (press Enter on the password field;
--                 remember me off = the session is not saved)
--                 The server checks the password and the HWID. The first time an account logs in, the
--                 HWID of that device is saved on the account; from then on only that device can log in.
--   WELCOME page  Shown on load when this device already has a saved session (small, compact window).
--                 "Welcome back, We remembered who you are" + the account info + Continue / Log out.
--                 The "Key expires" row asks the server (POST <ApiUrl>expiry) and then counts down live,
--                 for example "3d 4h left" or "Lifetime". Continue -> OnSuccess. Log out -> the saved
--                 session is deleted and the KEY page shows.
--
-- ANTI TAMPERING
--   1. The saved session file is signed. The signature covers token, username, expiry and HWID, so
--      changing the name (or anything else) in the file makes the signature wrong. A session with a
--      wrong signature is deleted and the KEY page shows. A copy of the file from another device
--      fails too, because the HWID is part of the signature.
--   2. Verify = true makes "Continue" ask the server first (POST <ApiUrl>verify). The username and the
--      expiry shown and passed on come from the server's answer, never from the file. Revoked accounts
--      and revoked tokens stop working at once. This is the strong protection; the local signature
--      alone can be beaten by someone who edits this script, because the Secret is inside it.
--
-- Nothing is decided on this device: every decision is made by the website (the Lovable server).
-- This file only shows the UI and sends these requests:
--   POST <ApiUrl>register   { key, username, password, hwid }
--   POST <ApiUrl>login      { username, password, hwid }
--   POST <ApiUrl>verify     { token, username, hwid }      (only when Verify = true)
--   POST <ApiUrl>expiry     { token, hwid }                (the welcome page: how long the key still lasts)
-- Every answer is JSON: { ok = true/false, message = "...", token = "...", username = "...", expires_at = "...", key = "..." }
-- login and verify also send  key = the key the account was made with  and  key_expires_at = a date, or null for
-- a lifetime key. expiry sends back  key, expires_at, seconds_left, lifetime, expired.
--
--   local auth = Auth.new({
--       Name = "Y1Auth",
--       Title = "yur1",                                      -- shown in the title strip, last character in white, the rest in red
--       ApiUrl = "https://xxxx.supabase.co/functions/v1/",   -- must end with a slash
--       SessionFile = "Y1Auth_session.json",                 -- optional, where the session is remembered
--       Secret = "change-this-to-your-own-random-text",      -- optional, used to sign the session file
--       Verify = true,                                       -- optional, on by default (false = skip the server check)
--       Endpoints = { verify = "https://..." },              -- optional, verify / expiry already default to yur1.lovable.app
--       OnSuccess = function(session, position) end,         -- session = { token, username, expires_at, key, key_expires_at, lifetime, hwid }
--       OnClose = function() end,                            -- only fires if you call auth:Close(false) yourself
--   })
--   auth:Close(instant)

local Auth = {}

function Auth.new(opts)
	opts = opts or {}
	local guiName = opts.Name or "Y1Auth"
	local title = opts.Title or "yur1"
	local API = opts.ApiUrl or ""
	local SESSION_FILE = opts.SessionFile or "Y1Auth_session.json"
	local SECRET = opts.Secret or "y1-session-secret-change-me"
	local VERIFY = (opts.Verify ~= false) -- on by default, pass Verify = false to turn it off
	-- optional: full URLs per endpoint, for when register / login do not share one base url
	local EP = {
		verify = "https://yur1.lovable.app/api/public/verify",
		expiry = "https://yur1.lovable.app/api/public/expiry",
	}
	if type(opts.Endpoints) == "table" then
		for k, v in pairs(opts.Endpoints) do
			EP[k] = v
		end
	end

	local Players = game:GetService("Players")
	local TweenService = game:GetService("TweenService")
	local UserInputService = game:GetService("UserInputService")
	local HttpService = game:GetService("HttpService")
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	-- only one auth window at a time
	do
		local old = playerGui:FindFirstChild(guiName)
		if old then
			old:Destroy()
		end
	end

	local W = {}
	local alive = true
	local busy = false
	local finished = false
	local page = "key"
	local current = nil -- the remembered session shown on the welcome page

	---------------------------------------------------------------------
	-- THEME (flat and square, small lowercase text, red accent)
	---------------------------------------------------------------------
	local BG         = Color3.fromRGB(22, 22, 22)     -- window body
	local HEAD_BG    = Color3.fromRGB(30, 30, 30)     -- title strip and footer
	local TAB_OFF    = Color3.fromRGB(34, 34, 34)     -- the tab that is not selected
	local WELL       = Color3.fromRGB(14, 14, 14)     -- fields
	local BTN_TOP    = Color3.fromRGB(68, 68, 72)     -- button gradient, top
	local BTN_BOTTOM = Color3.fromRGB(30, 30, 32)     -- button gradient, bottom
	local BTN_BG     = Color3.fromRGB(214, 214, 214)  -- multiplies the gradient: a little darker at rest
	local BTN_HOVER  = Color3.fromRGB(255, 255, 255)  -- full brightness on hover
	local BORDER     = Color3.fromRGB(54, 54, 54)
	local BORDER_HI  = Color3.fromRGB(88, 88, 88)     -- field border on hover
	local TEXT_COLOR = Color3.fromRGB(236, 236, 238)
	local DIM_TEXT   = Color3.fromRGB(128, 128, 132)
	local GOOD       = Color3.fromRGB(110, 200, 140)
	local BAD        = Color3.fromRGB(214, 90, 90)
	local ACCENT     = Color3.fromRGB(196, 92, 92)    -- "yur" in the title, top line, selected tab, focus ring
	local TAB_GRAD_TOP    = Color3.fromRGB(150, 66, 66)   -- selected tab gradient, deeper red at the top
	local TAB_GRAD_BOTTOM = Color3.fromRGB(240, 160, 160) -- selected tab gradient, lighter red at the bottom
	local TAB_STRIP       = Color3.fromRGB(16, 16, 16)    -- the dark backing strip behind the tabs

	local FONT       = Enum.Font.SourceSansSemibold
	local FONT_BOLD  = Enum.Font.SourceSansBold
	local TEXT_SIZE  = 15
	local SMALL_SIZE = 14

	local FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local SMOOTH = TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	local POP = TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local LEAVE = TweenInfo.new(0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.In)

	---------------------------------------------------------------------
	-- HELPERS
	---------------------------------------------------------------------
	local function new(class, props, parent)
		local o = Instance.new(class)
		for k, v in pairs(props) do
			o[k] = v
		end
		o.Parent = parent
		return o
	end

	local function stroke(obj, color, thickness, transparency)
		local s = Instance.new("UIStroke")
		s.Color = color
		s.Thickness = thickness or 1
		s.Transparency = transparency or 0
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Parent = obj
		return s
	end

	local function label(parent, text, pos, size, font, textSize, color, align)
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.Position = pos
		l.Size = size
		l.Font = font
		l.Text = text
		l.TextColor3 = color
		l.TextSize = textSize
		l.TextXAlignment = align or Enum.TextXAlignment.Left
		l.TextTruncate = Enum.TextTruncate.AtEnd
		l.Parent = parent
		return l
	end

	local function escape(s)
		s = string.gsub(s, "&", "&amp;")
		s = string.gsub(s, "<", "&lt;")
		s = string.gsub(s, ">", "&gt;")
		return s
	end

	---------------------------------------------------------------------
	-- HWID + HTTP
	---------------------------------------------------------------------
	-- the id of this device: the executor's own id when it has one, else Roblox's client id
	local function getHwid()
		local id = nil
		local ok, res = pcall(function()
			if type(gethwid) == "function" then
				return gethwid()
			end
			return nil
		end)
		if ok and type(res) == "string" and res ~= "" then
			id = res
		end
		if id == nil then
			local ok2, res2 = pcall(function()
				return game:GetService("RbxAnalyticsService"):GetClientId()
			end)
			if ok2 and type(res2) == "string" and res2 ~= "" then
				id = res2
			end
		end
		return id
	end

	local function httpRequest()
		return (syn and syn.request) or (http and http.request) or http_request or request
	end

	-- sends a POST to the server and returns the decoded answer table (never throws)
	local function post(path, data)
		local req = httpRequest()
		if req == nil then
			return { ok = false, message = "This executor cannot send web requests." }
		end
		local okSend, res = pcall(function()
			return req({
				Url = EP[path] or (API .. path),
				Method = "POST",
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode(data),
			})
		end)
		if not okSend or type(res) ~= "table" then
			return { ok = false, message = "Could not reach the server. Try again." }
		end
		local body = res.Body
		if type(body) ~= "string" or body == "" then
			return { ok = false, message = "The server sent an empty answer (" .. tostring(res.StatusCode) .. ")." }
		end
		local okDec, decoded = pcall(function()
			return HttpService:JSONDecode(body)
		end)
		if not okDec or type(decoded) ~= "table" then
			return { ok = false, message = "The server sent an answer that could not be read." }
		end
		return decoded
	end

	---------------------------------------------------------------------
	-- REMEMBERED SESSION (saved in a signed file, never throws)
	---------------------------------------------------------------------
	-- a 64 bit keyed checksum (two 32 bit parts) over everything that matters in the session.
	-- Change any character of token, username, expiry, HWID or key expiry and the signature no longer matches.
	-- (the key expiry parts are only added when they exist, so session files from older versions still verify)
	local function sign(s)
		local str = tostring(s.token) .. "|" .. tostring(s.username) .. "|" .. tostring(s.expires_at)
			.. "|" .. tostring(s.hwid) .. "|" .. tostring(s.key) .. "|" .. SECRET
		if s.key_expires_at ~= nil then
			str = str .. "|ke" .. tostring(s.key_expires_at)
		end
		if s.lifetime ~= nil then
			str = str .. "|lt" .. tostring(s.lifetime)
		end
		local h1 = 5381
		local h2 = 52711
		for i = 1, #str do
			local b = string.byte(str, i)
			h1 = (h1 * 131 + b + i) % 4294967291
			h2 = (h2 * 257 + b * (i % 7 + 1)) % 4294967279
		end
		return string.format("%08x%08x", h1, h2)
	end

	local function saveSession(session)
		pcall(function()
			if type(writefile) == "function" then
				local out = {
					token = session.token,
					username = session.username,
					expires_at = session.expires_at,
					hwid = session.hwid,
				}
				out.key = session.key
				out.key_expires_at = session.key_expires_at
				out.lifetime = session.lifetime
				out.sig = sign(out)
				writefile(SESSION_FILE, HttpService:JSONEncode(out))
			end
		end)
	end

	local function clearSession()
		pcall(function()
			if type(isfile) == "function" and type(delfile) == "function" and isfile(SESSION_FILE) then
				delfile(SESSION_FILE)
			end
		end)
	end

	-- how many seconds until an ISO date like 2026-12-01T10:00:00Z (negative = already past), nil if unreadable
	local function secondsUntil(stamp)
		if type(stamp) ~= "string" then
			return nil
		end
		local y, mo, d, h, mi, s = string.match(stamp, "(%d+)-(%d+)-(%d+)[T ](%d+):(%d+):(%d+)")
		if y == nil then
			return nil
		end
		local ok, res = pcall(function()
			local t = os.time({
				year = tonumber(y), month = tonumber(mo), day = tonumber(d),
				hour = tonumber(h), min = tonumber(mi), sec = tonumber(s),
			})
			local off = os.time(os.date("*t")) - os.time(os.date("!*t"))
			return (t + off) - os.time()
		end)
		if ok and type(res) == "number" then
			return res
		end
		return nil
	end

	-- true when an ISO date is in the past (unreadable dates count as not expired)
	local function isExpired(stamp)
		local left = secondsUntil(stamp)
		if left == nil then
			return false
		end
		return left < 0
	end

	-- 273600 -> "3d 4h left", 15120 -> "4h 12m left", 725 -> "12m 5s left"
	local function formatLeft(sec)
		sec = math.floor(sec)
		local d = math.floor(sec / 86400)
		local h = math.floor((sec % 86400) / 3600)
		local m = math.floor((sec % 3600) / 60)
		local s = sec % 60
		if d > 0 then
			return d .. "d " .. h .. "h left"
		elseif h > 0 then
			return h .. "h " .. m .. "m left"
		elseif m > 0 then
			return m .. "m " .. s .. "s left"
		end
		return s .. "s left"
	end

	-- the server sends key_expires_at = null for a lifetime key (a missing date means lifetime)
	local function lifetimeOf(res)
		if type(res.lifetime) == "boolean" then
			return res.lifetime
		end
		return res.key_expires_at == nil
	end

	-- returns the saved session when it is genuine and still good, else nil (and removes a bad file)
	-- second value: a short reason when a file was thrown away
	local function loadSession()
		local raw = nil
		local ok, res = pcall(function()
			if type(isfile) == "function" and type(readfile) == "function" and isfile(SESSION_FILE) then
				return readfile(SESSION_FILE)
			end
			return nil
		end)
		if ok and type(res) == "string" and res ~= "" then
			raw = res
		end
		if raw == nil then
			return nil, nil
		end
		local okDec, s = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		if not okDec or type(s) ~= "table" or type(s.token) ~= "string" or s.token == ""
			or type(s.username) ~= "string" or s.username == "" or type(s.sig) ~= "string" then
			clearSession()
			return nil, "Saved login was damaged. Please log in again."
		end
		-- tamper check: the signature must match what is in the file
		if s.sig ~= sign(s) then
			clearSession()
			return nil, "Saved login was changed. Please log in again."
		end
		-- the file must belong to this device
		if s.hwid ~= getHwid() then
			clearSession()
			return nil, "Saved login is from another device. Please log in again."
		end
		if isExpired(s.expires_at) then
			clearSession()
			return nil, "Saved login expired. Please log in again."
		end
		return s, nil
	end

	---------------------------------------------------------------------
	-- WINDOW
	---------------------------------------------------------------------
	local WIN_W = 440
	local WIN_H = 320
	local HEAD_H = 28
	local TAB_H = 36
	local TAB_INSET = 5 -- space around the tabs inside the strip
	local TAB_GAP = 6   -- space between the two tabs
	local FOOT_H = 26
	local PAD = 14
	local TOP_GAP = 14
	local FIELD_H = 30

	local gui = new("ScreenGui", {
		Name = guiName,
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 1001,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, playerGui)

	local fitScale = 1
	do
		local cam = workspace.CurrentCamera
		if cam then
			local vp = cam.ViewportSize
			fitScale = math.min(1, (vp.X - 24) / WIN_W, (vp.Y - 24) / WIN_H)
			fitScale = math.max(0.5, fitScale)
		end
	end

	local window = new("CanvasGroup", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIN_W, WIN_H),
		BackgroundColor3 = BG,
		BorderSizePixel = 0,
		GroupTransparency = 1,
	}, gui)
	local windowScale = new("UIScale", { Scale = fitScale * 0.92 }, window)

	do
		local outline = new("Frame", {
			Name = "Outline",
			Position = UDim2.fromOffset(1, 1),
			Size = UDim2.new(1, -2, 1, -2),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 20,
		}, window)
		stroke(outline, BORDER, 1, 0)
		new("Frame", {
			Name = "AccentLine",
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
			ZIndex = 21,
		}, window)
	end

	local function setWinSize(w, h, animate)
		local size = UDim2.fromOffset(w, h)
		if animate then
			TweenService:Create(window, SMOOTH, { Size = size }):Play()
		else
			window.Size = size
		end
	end

	-- title strip: "yur1 / date" on the left (yur in red, the last character in white), the account name on the right
	local header = new("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, HEAD_H),
		BackgroundColor3 = HEAD_BG,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, window)
	new("Frame", {
		Position = UDim2.new(0, 0, 1, -1),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = BORDER,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, header)

	local titleHead = string.sub(title, 1, -2)
	local titleTail = string.sub(title, -1)
	new("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(PAD, 2),
		Size = UDim2.new(0.7, -PAD, 1, -2),
		Font = FONT_BOLD,
		TextSize = TEXT_SIZE,
		TextColor3 = TEXT_COLOR,
		TextXAlignment = Enum.TextXAlignment.Left,
		RichText = true,
		Text = "<font color=\"rgb(196,92,92)\">" .. escape(titleHead) .. "</font>" .. escape(titleTail)
			.. "  /  " .. os.date("%m/%d/%Y"),
		ZIndex = 3,
	}, header)

	local userLabel = new("TextLabel", {
		Name = "User",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Position = UDim2.new(1, -PAD, 0, 2),
		Size = UDim2.new(0.3, -PAD, 1, -2),
		Font = FONT_BOLD,
		TextSize = TEXT_SIZE,
		TextColor3 = TEXT_COLOR,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = "guest",
		ZIndex = 3,
	}, header)

	-- two tabs: login | register, sitting in a darker strip with space around and between them.
	-- The selected one gets a red gradient that gets lighter the further down it goes.
	local tabs = new("Frame", {
		Name = "Tabs",
		Position = UDim2.fromOffset(0, HEAD_H),
		Size = UDim2.new(1, 0, 0, TAB_H),
		BackgroundColor3 = TAB_STRIP,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, window)
	new("Frame", {
		Position = UDim2.new(0, 0, 1, -1),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = BORDER,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, tabs)

	-- The gradient sits on a frame BEHIND the text button (a UIGradient on a text button would
	-- tint the text too). Returns the button, the fill, its gradient and its border.
	local function makeTab(side, text)
		local pos = UDim2.fromOffset(TAB_INSET, TAB_INSET)
		if side == 1 then
			pos = UDim2.new(0.5, TAB_GAP / 2, 0, TAB_INSET)
		end
		local size = UDim2.new(0.5, -(TAB_INSET + TAB_GAP / 2), 1, -(TAB_INSET * 2))
		local fill = new("Frame", {
			Name = "TabFill",
			Position = pos,
			Size = size,
			BackgroundColor3 = TAB_OFF,
			BorderSizePixel = 0,
			ZIndex = 3,
		}, tabs)
		local grad = new("UIGradient", {
			Rotation = 90,
			Enabled = false,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, TAB_GRAD_TOP),
				ColorSequenceKeypoint.new(1, TAB_GRAD_BOTTOM),
			}),
		}, fill)
		local st = stroke(fill, BORDER, 1, 0)
		local b = new("TextButton", {
			AutoButtonColor = false,
			Position = pos,
			Size = size,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Font = FONT,
			Text = text,
			TextSize = TEXT_SIZE,
			TextColor3 = DIM_TEXT,
			ZIndex = 4,
		}, tabs)
		return b, fill, grad, st
	end
	local tabLogin, fillLogin, gradLogin, strokeLogin = makeTab(0, "login")
	local tabKey, fillKey, gradKey, strokeKey = makeTab(1, "register")

	local content = new("Frame", {
		Name = "Content",
		Position = UDim2.fromOffset(0, HEAD_H + TAB_H),
		Size = UDim2.new(1, 0, 1, -(HEAD_H + TAB_H + FOOT_H)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, window)

	-- footer: the message line (errors in red, good news in green)
	local foot = new("Frame", {
		Name = "Footer",
		Position = UDim2.new(0, 0, 1, -FOOT_H),
		Size = UDim2.new(1, 0, 0, FOOT_H),
		BackgroundColor3 = HEAD_BG,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, window)
	new("Frame", {
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = BORDER,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, foot)
	local statusLine = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(PAD, 1),
		Size = UDim2.new(1, -PAD * 2, 1, -1),
		Font = FONT,
		Text = "",
		TextColor3 = BAD,
		TextSize = SMALL_SIZE,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
	}, foot)

	-- a quick side-to-side shake of the window when something went wrong
	local function shake()
		task.spawn(function()
			local base = window.Position
			local offs = { 7, -7, 4, -4, 0 }
			for i = 1, #offs do
				if not alive or finished then
					return
				end
				local tw = TweenService:Create(window, TweenInfo.new(0.045, Enum.EasingStyle.Quad), {
					Position = UDim2.new(base.X.Scale, base.X.Offset + offs[i], base.Y.Scale, base.Y.Offset),
				})
				tw:Play()
				tw.Completed:Wait()
			end
		end)
	end

	local function setStatus(text, good)
		statusLine.Text = text or ""
		if good then
			statusLine.TextColor3 = GOOD
		else
			statusLine.TextColor3 = BAD
		end
		if text ~= nil and text ~= "" then
			statusLine.TextTransparency = 1
			TweenService:Create(statusLine, FAST, { TextTransparency = 0 }):Play()
			if not good then
				shake()
			end
		end
	end

	---------------------------------------------------------------------
	-- DRAGGING (hold the title strip: while it moves the window turns into a blank page with the logo)
	---------------------------------------------------------------------
	local veil = new("Frame", {
		Name = "Veil",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BG,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = true,
		Visible = false,
		ZIndex = 15,
	}, window)

	local veilLogo = new("Frame", {
		Name = "Logo",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 90),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		ZIndex = 16,
	}, veil)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, veilLogo)
	local veilScale = new("UIScale", { Scale = 0.8 }, veilLogo)

	local function logoPart(text, order, color)
		return new("TextLabel", {
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.fromOffset(0, 90),
			AutomaticSize = Enum.AutomaticSize.X,
			Font = Enum.Font.GothamBlack,
			Text = text,
			TextSize = 76,
			TextColor3 = color,
			TextTransparency = 1,
			ZIndex = 16,
		}, veilLogo)
	end
	local logoFirst = logoPart(string.sub(title, 1, 1), 1, ACCENT)
	local logoLast = logoPart(string.sub(title, -1), 2, Color3.new(1, 1, 1))
	new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(250, 250, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(128, 128, 138)),
		}),
	}, logoLast)

	local VEIL_IN = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local VEIL_OUT = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	local LOGO_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

	local dragging = false
	local veilToken = 0
	local dragMove = nil
	local dragEnd = nil

	-- on = the page goes blank and the logo pops in; off = everything comes back
	local function setVeil(on)
		veilToken = veilToken + 1
		local mine = veilToken
		if on then
			veil.Visible = true
			TweenService:Create(veil, VEIL_IN, { BackgroundTransparency = 0 }):Play()
			TweenService:Create(logoFirst, VEIL_IN, { TextTransparency = 0 }):Play()
			TweenService:Create(logoLast, VEIL_IN, { TextTransparency = 0 }):Play()
			TweenService:Create(veilScale, POP, { Scale = 1 }):Play()
			TweenService:Create(windowScale, SMOOTH, { Scale = fitScale * 0.975 }):Play()
		else
			TweenService:Create(veil, VEIL_OUT, { BackgroundTransparency = 1 }):Play()
			TweenService:Create(logoFirst, LOGO_OUT, { TextTransparency = 1 }):Play()
			TweenService:Create(logoLast, LOGO_OUT, { TextTransparency = 1 }):Play()
			TweenService:Create(veilScale, VEIL_OUT, { Scale = 0.85 }):Play()
			TweenService:Create(windowScale, POP, { Scale = fitScale }):Play()
			task.delay(VEIL_OUT.Time + 0.03, function()
				if alive and mine == veilToken then
					veil.Visible = false
				end
			end)
		end
	end

	local function stopDrag()
		if dragMove then
			dragMove:Disconnect()
			dragMove = nil
		end
		if dragEnd then
			dragEnd:Disconnect()
			dragEnd = nil
		end
		if dragging then
			dragging = false
			if alive and not finished then
				setVeil(false)
			end
		end
	end

	local function startDrag(input)
		if dragging or finished or not alive then
			return
		end
		dragging = true
		local startMouse = input.Position
		local startPos = window.Position
		setVeil(true)

		dragMove = UserInputService.InputChanged:Connect(function(change)
			if change.UserInputType ~= Enum.UserInputType.MouseMovement
				and change.UserInputType ~= Enum.UserInputType.Touch then
				return
			end
			local cam = workspace.CurrentCamera
			local vp = Vector2.new(1920, 1080)
			if cam then
				vp = cam.ViewportSize
			end
			local halfW = window.AbsoluteSize.X / 2
			local halfH = window.AbsoluteSize.Y / 2
			local cx = vp.X * startPos.X.Scale + startPos.X.Offset + (change.Position.X - startMouse.X)
			local cy = vp.Y * startPos.Y.Scale + startPos.Y.Offset + (change.Position.Y - startMouse.Y)
			cx = math.clamp(cx, 80 - halfW, vp.X + halfW - 80)
			cy = math.clamp(cy, halfH, vp.Y - 40 + halfH)
			window.Position = UDim2.new(startPos.X.Scale, cx - vp.X * startPos.X.Scale,
				startPos.Y.Scale, cy - vp.Y * startPos.Y.Scale)
		end)
		dragEnd = UserInputService.InputEnded:Connect(function(done)
			if done.UserInputType == Enum.UserInputType.MouseButton1
				or done.UserInputType == Enum.UserInputType.Touch then
				stopDrag()
			end
		end)
	end

	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			startDrag(input)
		end
	end)

	---------------------------------------------------------------------
	-- CONTROLS
	---------------------------------------------------------------------
	local function newPage(name, visible)
		return new("Frame", {
			Name = name,
			Position = UDim2.fromOffset(PAD, TOP_GAP),
			Size = UDim2.new(1, -PAD * 2, 1, -TOP_GAP),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = visible,
		}, content)
	end

	-- the two columns of a page: side 0 = left, side 1 = right
	local function column(parent, side)
		local pos = UDim2.new(0, 0, 0, 0)
		if side == 1 then
			pos = UDim2.new(0.5, 7, 0, 0)
		end
		return new("Frame", {
			Position = pos,
			Size = UDim2.new(0.5, -7, 1, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, parent)
	end

	local function heading(parent, text)
		return label(parent, text, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 18), FONT_BOLD, TEXT_SIZE, TEXT_COLOR)
	end

	local function hint(parent, y, text)
		local l = label(parent, text, UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, 52), FONT, SMALL_SIZE, DIM_TEXT)
		l.TextWrapped = true
		l.TextTruncate = Enum.TextTruncate.None
		l.TextYAlignment = Enum.TextYAlignment.Top
		return l
	end

	-- a bordered group box with a title; returns the frame inside it (12px from the left and right edge)
	-- side: nil = full width, 0 = left half, 1 = right half
	local PANEL_H = 212
	local function makePanel(parent, side, title)
		local pos = UDim2.fromOffset(0, 0)
		local size = UDim2.new(1, 0, 0, PANEL_H)
		if side == 0 then
			size = UDim2.new(0.5, -7, 0, PANEL_H)
		elseif side == 1 then
			pos = UDim2.new(0.5, 7, 0, 0)
			size = UDim2.new(0.5, -7, 0, PANEL_H)
		end
		local panel = new("Frame", {
			Name = "Panel",
			Position = pos,
			Size = size,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, parent)
		stroke(panel, BORDER, 1, 0)
		local inner = new("Frame", {
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(1, -24, 1, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, panel)
		label(inner, title, UDim2.fromOffset(0, 9), UDim2.new(1, 0, 0, 18), FONT_BOLD, TEXT_SIZE, TEXT_COLOR)
		return inner
	end

	-- a labelled text field. masked = shows * instead of the text (the real text is kept in f.real)
	-- eye = a show / hide switch on the right of a masked field
	-- lightCaption = the caption is dim and turns white and bold while the field has focus
	local function makeField(parent, y, caption, placeholder, masked, eye, lightCaption)
		local f = { real = "", revealed = false }
		local capColor = TEXT_COLOR
		if lightCaption then
			capColor = DIM_TEXT
		end
		local cap = label(parent, caption, UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, 16), FONT, SMALL_SIZE, capColor)
		local box = new("TextBox", {
			Position = UDim2.fromOffset(0, y + 17),
			Size = UDim2.new(1, 0, 0, FIELD_H),
			BackgroundColor3 = WELL,
			BorderSizePixel = 0,
			Font = FONT,
			TextSize = SMALL_SIZE,
			TextColor3 = TEXT_COLOR,
			PlaceholderText = placeholder,
			PlaceholderColor3 = DIM_TEXT,
			Text = "",
			ClearTextOnFocus = false,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, parent)
		local padRight = 8
		if masked and eye then
			padRight = 46
		end
		new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, padRight) }, box)
		local st = stroke(box, BORDER, 1, 0)
		f.box = box

		local focused = false
		box.MouseEnter:Connect(function()
			if not focused then
				TweenService:Create(st, FAST, { Color = BORDER_HI }):Play()
			end
		end)
		box.MouseLeave:Connect(function()
			if not focused then
				TweenService:Create(st, FAST, { Color = BORDER }):Play()
			end
		end)
		box.Focused:Connect(function()
			focused = true
			TweenService:Create(st, FAST, { Color = ACCENT }):Play()
			if lightCaption then
				cap.Font = FONT_BOLD
				TweenService:Create(cap, FAST, { TextColor3 = TEXT_COLOR }):Play()
			end
		end)
		box.FocusLost:Connect(function(enterPressed)
			focused = false
			TweenService:Create(st, FAST, { Color = BORDER }):Play()
			if lightCaption then
				cap.Font = FONT
				TweenService:Create(cap, FAST, { TextColor3 = DIM_TEXT }):Play()
			end
			if enterPressed and f.onEnter then
				f.onEnter()
			end
		end)

		if masked then
			-- the box shows only stars. When the text changes we work out what was typed / deleted by
			-- comparing the stars at the start and the end, and keep the real password in f.real
			local guard = false
			box:GetPropertyChangedSignal("Text"):Connect(function()
				if guard then
					return
				end
				if f.revealed then
					f.real = box.Text
					return
				end
				local t = box.Text
				local m = #f.real
				local n = #t
				local ms = math.min(m, n)
				local i = 0
				while i < ms and string.sub(t, i + 1, i + 1) == "*" do
					i = i + 1
				end
				local j = 0
				while j < ms - i and string.sub(t, n - j, n - j) == "*" do
					j = j + 1
				end
				local inserted = string.sub(t, i + 1, n - j)
				f.real = string.sub(f.real, 1, i) .. inserted .. string.sub(f.real, m - j + 1)
				local shown = string.rep("*", #f.real)
				if t ~= shown then
					guard = true
					box.Text = shown
					guard = false
				end
			end)

			if eye then
				local toggle = new("TextButton", {
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, 42, 0.5, 0),
					Size = UDim2.fromOffset(38, 20),
					BackgroundTransparency = 1,
					BorderSizePixel = 0,
					AutoButtonColor = false,
					Font = FONT,
					Text = "show",
					TextSize = 13,
					TextColor3 = DIM_TEXT,
				}, box)
				toggle.MouseEnter:Connect(function()
					TweenService:Create(toggle, FAST, { TextColor3 = TEXT_COLOR }):Play()
				end)
				toggle.MouseLeave:Connect(function()
					TweenService:Create(toggle, FAST, { TextColor3 = DIM_TEXT }):Play()
				end)
				toggle.Activated:Connect(function()
					f.revealed = not f.revealed
					guard = true
					if f.revealed then
						box.Text = f.real
						toggle.Text = "hide"
					else
						box.Text = string.rep("*", #f.real)
						toggle.Text = "show"
					end
					guard = false
				end)
			end
		end

		function f.get()
			if masked then
				return f.real
			end
			return box.Text
		end
		function f.clear()
			f.real = ""
			box.Text = ""
		end
		return f
	end

	-- a read only box that looks like a field (used on the welcome page, nothing in it can be typed into)
	local function readBox(parent, y, caption, rightPad)
		label(parent, caption, UDim2.fromOffset(0, y), UDim2.new(1, 0, 0, 16), FONT, SMALL_SIZE, TEXT_COLOR)
		local box = new("Frame", {
			Position = UDim2.fromOffset(0, y + 17),
			Size = UDim2.new(1, 0, 0, FIELD_H),
			BackgroundColor3 = WELL,
			BorderSizePixel = 0,
		}, parent)
		stroke(box, BORDER, 1, 0)
		local val = label(box, "", UDim2.fromOffset(8, 0), UDim2.new(1, -(8 + (rightPad or 8)), 1, 0),
			FONT, SMALL_SIZE, TEXT_COLOR)
		return val, box
	end

	-- a full width button with a vertical gradient and a thin border; the border turns red on hover.
	-- The gradient sits on a frame behind the text button, so the text colour is not touched by it.
	-- (only the welcome page uses these now: continue / log out)
	local function makeButton(parent, y, text)
		local holder = new("Frame", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, FIELD_H),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, parent)
		local fill = new("Frame", {
			Name = "Fill",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = BTN_BG,
			BorderSizePixel = 0,
			ZIndex = 1,
		}, holder)
		new("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, BTN_TOP),
				ColorSequenceKeypoint.new(1, BTN_BOTTOM),
			}),
		}, fill)
		local st = stroke(fill, BORDER, 1, 0)
		local b = new("TextButton", {
			AutoButtonColor = false,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Font = FONT_BOLD,
			Text = text,
			TextSize = SMALL_SIZE,
			TextColor3 = TEXT_COLOR,
			ZIndex = 2,
		}, holder)
		b.MouseEnter:Connect(function()
			TweenService:Create(fill, FAST, { BackgroundColor3 = BTN_HOVER }):Play()
			TweenService:Create(st, FAST, { Color = ACCENT }):Play()
		end)
		b.MouseLeave:Connect(function()
			TweenService:Create(fill, FAST, { BackgroundColor3 = BTN_BG }):Play()
			TweenService:Create(st, FAST, { Color = BORDER }):Play()
		end)
		return b
	end

	---------------------------------------------------------------------
	-- THE PAGES
	---------------------------------------------------------------------
	local keyPage = newPage("KeyPage", true)
	local loginPage = newPage("LoginPage", false)
	local welcomePage = newPage("WelcomePage", false)

	-- REGISTER page: an "account" panel on the left, a "license" panel (key) on the right. No button:
	-- Enter on the license key field registers.
	local kLeft = makePanel(keyPage, 0, "account")
	local kRight = makePanel(keyPage, 1, "license")
	local kUser = makeField(kLeft, 34, "username", "type here", false)
	local kPass = makeField(kLeft, 90, "password", "type here", true, true)
	local kConfirm = makeField(kLeft, 146, "confirm password", "type here", true, false)
	local kKey = makeField(kRight, 34, "license key", "Y1-XXXX-XXXX-XXXX", false)
	hint(kRight, 90, "your key is used up when the account is created. press enter on the key field to register.")

	-- LOGIN page: one "credentials" panel (username, password, remember me). No button:
	-- Enter on the password field logs in.
	local lUser, lPass
	local rememberState = { on = true }
	do
		local inner = makePanel(loginPage, nil, "credentials")
		lUser = makeField(inner, 34, "username", "type here", false, false, true)
		lPass = makeField(inner, 90, "password", "type here", true, true, true)

		local row = new("TextButton", {
			Position = UDim2.fromOffset(0, 148),
			Size = UDim2.fromOffset(130, 18),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "",
		}, inner)
		local box = new("Frame", {
			Position = UDim2.fromOffset(0, 2),
			Size = UDim2.fromOffset(14, 14),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
		}, row)
		local boxStroke = stroke(box, ACCENT, 1, 0)

		-- the check mark: a short and a long arm, drawn with two turned bars
		local mark = new("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
		}, box)
		new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(4.75, 8.75),
			Size = UDim2.fromOffset(4, 2),
			Rotation = 45,
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
		}, mark)
		new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(8.5, 7.25),
			Size = UDim2.fromOffset(7, 2),
			Rotation = -48,
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
		}, mark)
		local rowText = label(row, "remember me", UDim2.fromOffset(22, 0), UDim2.new(1, -22, 1, 0),
			FONT, SMALL_SIZE, TEXT_COLOR)

		local function paintRemember()
			mark.Visible = rememberState.on
			if rememberState.on then
				box.BackgroundColor3 = ACCENT
				boxStroke.Color = ACCENT
				rowText.TextColor3 = TEXT_COLOR
			else
				box.BackgroundColor3 = WELL
				boxStroke.Color = BORDER_HI
				rowText.TextColor3 = DIM_TEXT
			end
		end
		row.Activated:Connect(function()
			rememberState.on = not rememberState.on
			paintRemember()
		end)

		label(inner, "press enter on the password field to log in.", UDim2.fromOffset(0, 176),
			UDim2.new(1, 0, 0, 16), FONT, SMALL_SIZE, DIM_TEXT)
	end

	-- WELCOME page: the remembered account (read only) + continue / log out
	local wLeft = column(welcomePage, 0)
	local wRight = column(welcomePage, 1)
	heading(wLeft, "account")
	heading(wRight, "session")
	local infoUser = readBox(wLeft, 30, "username")
	local infoExpires = readBox(wLeft, 96, "key expires")
	local keyVal, keyBox = readBox(wLeft, 162, "key", 48)
	hint(wRight, 30, "welcome back, we remembered who you are.")
	local wContinue = makeButton(wRight, 139, "continue")
	local wLogout = makeButton(wRight, 179, "log out")

	-- the key: shown as stars until show is pressed
	local keyShown = false
	local keyShow = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -6, 0.5, 0),
		Size = UDim2.fromOffset(38, 20),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = FONT,
		Text = "show",
		TextSize = 13,
		TextColor3 = DIM_TEXT,
	}, keyBox)
	keyShow.MouseEnter:Connect(function()
		TweenService:Create(keyShow, FAST, { TextColor3 = TEXT_COLOR }):Play()
	end)
	keyShow.MouseLeave:Connect(function()
		TweenService:Create(keyShow, FAST, { TextColor3 = DIM_TEXT }):Play()
	end)

	local function paintKey()
		local k = nil
		if current ~= nil then
			k = current.key
		end
		if type(k) ~= "string" or k == "" then
			keyVal.Text = "not available"
			keyShow.Visible = false
			return
		end
		keyShow.Visible = true
		if keyShown then
			keyVal.Text = k
			keyShow.Text = "hide"
		else
			keyVal.Text = string.rep("*", #k)
			keyShow.Text = "show"
		end
	end
	keyShow.Activated:Connect(function()
		keyShown = not keyShown
		paintKey()
	end)

	-- the "key expires" row. mode: "none" (unknown), "checking" (asking the server), "lifetime", "timed"
	-- A timed key counts down live: target is the os.clock() moment it ends.
	local expiry = { mode = "none", target = 0 }

	local function paintExpiry()
		if expiry.mode == "checking" then
			infoExpires.Text = "checking..."
			infoExpires.TextColor3 = DIM_TEXT
		elseif expiry.mode == "lifetime" then
			infoExpires.Text = "lifetime"
			infoExpires.TextColor3 = TEXT_COLOR
		elseif expiry.mode == "timed" then
			local left = expiry.target - os.clock()
			if left <= 0 then
				infoExpires.Text = "expired"
				infoExpires.TextColor3 = BAD
			else
				infoExpires.Text = formatLeft(left)
				infoExpires.TextColor3 = TEXT_COLOR
			end
		else
			infoExpires.Text = "not available"
			infoExpires.TextColor3 = DIM_TEXT
		end
	end

	-- takes what the session already knows (from login / verify / the saved file)
	local function expiryFromSession(session)
		expiry.mode = "none"
		if session.lifetime == true then
			expiry.mode = "lifetime"
		elseif type(session.key_expires_at) == "string" then
			local left = secondsUntil(session.key_expires_at)
			if left ~= nil then
				expiry.mode = "timed"
				expiry.target = os.clock() + left
			end
		end
	end

	-- Enter jumps to the next field (the last one submits, see below)
	kUser.onEnter = function()
		kPass.box:CaptureFocus()
	end
	kPass.onEnter = function()
		kConfirm.box:CaptureFocus()
	end
	kConfirm.onEnter = function()
		kKey.box:CaptureFocus()
	end
	lUser.onEnter = function()
		lPass.box:CaptureFocus()
	end

	-- the selected tab: red gradient (lighter going down) + white text. The other one: flat dark, dim text.
	local function paintTabs()
		local isKey = (page == "key")
		fillKey.BackgroundColor3 = isKey and Color3.new(1, 1, 1) or TAB_OFF
		fillLogin.BackgroundColor3 = isKey and TAB_OFF or Color3.new(1, 1, 1)
		gradKey.Enabled = isKey
		gradLogin.Enabled = not isKey
		TweenService:Create(strokeKey, FAST, { Color = isKey and ACCENT or BORDER }):Play()
		TweenService:Create(strokeLogin, FAST, { Color = isKey and BORDER or ACCENT }):Play()
		TweenService:Create(tabKey, FAST, {
			TextColor3 = isKey and Color3.new(1, 1, 1) or DIM_TEXT,
		}):Play()
		TweenService:Create(tabLogin, FAST, {
			TextColor3 = isKey and DIM_TEXT or Color3.new(1, 1, 1),
		}):Play()
		tabKey.Font = isKey and FONT_BOLD or FONT
		tabLogin.Font = isKey and FONT or FONT_BOLD
	end

	-- the welcome page has no tabs, so its window is one tab shorter
	local function layoutFor(welcome)
		tabs.Visible = not welcome
		if welcome then
			content.Position = UDim2.fromOffset(0, HEAD_H)
			content.Size = UDim2.new(1, 0, 1, -(HEAD_H + FOOT_H))
		else
			content.Position = UDim2.fromOffset(0, HEAD_H + TAB_H)
			content.Size = UDim2.new(1, 0, 1, -(HEAD_H + TAB_H + FOOT_H))
		end
	end

	local function showPage(name, animate)
		page = name
		layoutFor(false)
		setWinSize(WIN_W, WIN_H, animate)
		welcomePage.Visible = false
		keyPage.Visible = (name == "key")
		loginPage.Visible = (name == "login")
		userLabel.Text = "guest"
		paintTabs()
	end

	-- asks the server how long the key still lasts and updates the row (and the saved file)
	local function fetchExpiry(session)
		task.spawn(function()
			local res = post("expiry", { token = session.token, hwid = session.hwid })
			if not alive or current ~= session or page ~= "welcome" then
				return
			end
			local got = false
			if res.ok ~= false then
				if res.lifetime == true then
					expiry.mode = "lifetime"
					session.lifetime = true
					session.key_expires_at = nil
					got = true
				elseif type(res.seconds_left) == "number" then
					expiry.mode = "timed"
					expiry.target = os.clock() + res.seconds_left
					session.lifetime = false
					if type(res.expires_at) == "string" then
						session.key_expires_at = res.expires_at
					end
					got = true
				elseif res.expired == true then
					expiry.mode = "timed"
					expiry.target = os.clock() - 1
					session.lifetime = false
					got = true
				elseif type(res.expires_at) == "string" then
					local left = secondsUntil(res.expires_at)
					if left ~= nil then
						expiry.mode = "timed"
						expiry.target = os.clock() + left
						session.lifetime = false
						session.key_expires_at = res.expires_at
						got = true
					end
				end
				if type(res.key) == "string" and res.key ~= "" then
					session.key = res.key
					paintKey()
				end
			end
			if got then
				saveSession(session)
			elseif expiry.mode == "checking" then
				expiry.mode = "none"
			end
			paintExpiry()
		end)
	end

	local function showWelcome(session, animate)
		current = session
		page = "welcome"
		layoutFor(true)
		setWinSize(WIN_W, WIN_H - TAB_H, animate)
		welcomePage.Visible = true
		keyPage.Visible = false
		loginPage.Visible = false
		statusLine.Text = ""
		userLabel.Text = tostring(session.username)

		infoUser.Text = tostring(session.username)
		keyShown = false
		paintKey()

		-- show what we already know, then ask the server for the exact time left
		expiryFromSession(session)
		if expiry.mode == "none" then
			expiry.mode = "checking"
		end
		paintExpiry()
		fetchExpiry(session)
	end

	showPage("key", false)

	---------------------------------------------------------------------
	-- ACTIONS
	---------------------------------------------------------------------
	-- btn can be nil (register and login have no button): then the busy text goes to the footer line
	local function setBusy(b, btn, idleText, busyText)
		busy = b
		if btn == nil then
			if b then
				setStatus(busyText, true)
			end
			return
		end
		if b then
			btn.Text = busyText
			btn.TextTransparency = 0.4
		else
			btn.Text = idleText
			btn.TextTransparency = 0
		end
	end

	local function trim(s)
		return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
	end

	-- fades the window out, closes it and hands the session to OnSuccess
	local function finish(session, wait)
		finished = true
		local leavePos = window.Position
		task.delay(wait, function()
			if not alive then
				return
			end
			TweenService:Create(window, LEAVE, { GroupTransparency = 1 }):Play()
			TweenService:Create(windowScale, LEAVE, { Scale = fitScale * 0.94 }):Play()
			task.delay(LEAVE.Time + 0.03, function()
				if not alive then
					return
				end
				local cb = opts.OnSuccess
				W:Close(true)
				if cb then
					local okCb, err = pcall(cb, session, leavePos)
					if not okCb then
						warn("[auth] OnSuccess error: " .. tostring(err))
					end
				end
			end)
		end)
	end

	local function doRegister()
		if busy or not alive or finished then
			return
		end
		local key = string.upper((string.gsub(kKey.get(), "%s", "")))
		local user = trim(kUser.get())
		local pass = kPass.get()
		local confirm = kConfirm.get()
		if key == "" then
			setStatus("Enter your key.")
			return
		end
		if #user < 3 or #user > 20 or string.find(user, "[^%w_]") then
			setStatus("Username: 3-20 letters, numbers or _")
			return
		end
		if #pass < 6 then
			setStatus("Password must be at least 6 characters.")
			return
		end
		if pass ~= confirm then
			setStatus("The two passwords do not match.")
			return
		end
		local hwid = getHwid()
		if hwid == nil then
			setStatus("Could not read this device's HWID.")
			return
		end
		setStatus("")
		setBusy(true, nil, "register", "please wait...")
		task.spawn(function()
			local res = post("register", { key = key, username = user, password = pass, hwid = hwid })
			if not alive then
				return
			end
			setBusy(false, nil, "register", "please wait...")
			if res.ok then
				-- account made: go to the login page with the username filled in
				lUser.box.Text = user
				lPass.clear()
				kKey.clear()
				kUser.clear()
				kPass.clear()
				kConfirm.clear()
				showPage("login", true)
				setStatus("Account created! Now log in.", true)
			else
				setStatus(tostring(res.message or "Could not create the account."))
			end
		end)
	end

	local function doLogin()
		if busy or not alive or finished then
			return
		end
		local user = trim(lUser.get())
		local pass = lPass.get()
		if user == "" or pass == "" then
			setStatus("Enter your username and password.")
			return
		end
		local hwid = getHwid()
		if hwid == nil then
			setStatus("Could not read this device's HWID.")
			return
		end
		setStatus("")
		setBusy(true, nil, "login", "logging in...")
		task.spawn(function()
			local res = post("login", { username = user, password = pass, hwid = hwid })
			if not alive then
				return
			end
			setBusy(false, nil, "login", "logging in...")
			if res.ok and type(res.token) == "string" and res.token ~= "" then
				local session = {
					token = res.token,
					username = res.username or user,
					key = res.key,
					expires_at = res.expires_at,
					key_expires_at = res.key_expires_at,
					lifetime = lifetimeOf(res),
					hwid = hwid,
				}
				if rememberState.on then
					saveSession(session)
				else
					clearSession()
				end
				setStatus("Welcome, " .. tostring(session.username) .. "!", true)
				finish(session, 0.6)
			else
				lPass.clear()
				setStatus(tostring(res.message or "Login failed."))
			end
		end)
	end

	-- throws the remembered session away and goes back to the starting page
	local function dropToStart(message, good)
		clearSession()
		current = nil
		expiry.mode = "none"
		lPass.clear()
		lUser.clear()
		showPage("key", true)
		if message ~= nil then
			setStatus(message, good)
		end
	end

	local function doContinue()
		if busy or not alive or finished or current == nil then
			return
		end
		if not VERIFY then
			finish(current, 0)
			return
		end
		-- ask the server: the name and expiry that are passed on come from its answer, not from the file
		local sess = current
		setBusy(true, wContinue, "continue", "checking...")
		task.spawn(function()
			local res = post("verify", { token = sess.token, username = sess.username, hwid = sess.hwid })
			if not alive then
				return
			end
			setBusy(false, wContinue, "continue", "checking...")
			if res.ok then
				local checked = {
					token = sess.token,
					username = res.username or sess.username,
					key = res.key or sess.key,
					expires_at = res.expires_at or sess.expires_at,
					key_expires_at = res.key_expires_at,
					lifetime = lifetimeOf(res),
					hwid = sess.hwid,
				}
				saveSession(checked)
				finish(checked, 0)
			else
				dropToStart(tostring(res.message or "Session is no longer valid. Please log in again."), false)
			end
		end)
	end

	local function doLogout()
		if busy or not alive or finished then
			return
		end
		dropToStart("You have been logged out.", true)
	end

	-- register and login have no buttons: Enter on the last field submits
	wContinue.Activated:Connect(doContinue)
	wLogout.Activated:Connect(doLogout)
	kKey.onEnter = doRegister
	lPass.onEnter = doLogin

	tabKey.Activated:Connect(function()
		if busy or page == "key" then
			return
		end
		setStatus("")
		showPage("key", true)
	end)
	tabLogin.Activated:Connect(function()
		if busy or page == "login" then
			return
		end
		setStatus("")
		showPage("login", true)
	end)

	---------------------------------------------------------------------
	-- PUBLIC API
	---------------------------------------------------------------------
	function W:Close(instant)
		if not alive then
			return
		end
		alive = false
		stopDrag()
		if instant then
			gui:Destroy()
		else
			TweenService:Create(window, LEAVE, { GroupTransparency = 1 }):Play()
			TweenService:Create(windowScale, LEAVE, { Scale = fitScale * 0.94 }):Play()
			task.delay(LEAVE.Time + 0.03, function()
				gui:Destroy()
			end)
		end
	end

	-- the "Key expires" row counts down live while the welcome page is open
	task.spawn(function()
		while alive do
			if page == "welcome" and not finished and expiry.mode == "timed" then
				paintExpiry()
			end
			task.wait(1)
		end
	end)

	-- a genuine saved session on this device: open on the small welcome page instead of the key page
	local saved, why = loadSession()
	if saved ~= nil then
		showWelcome(saved, false)
	elseif why ~= nil then
		setStatus(why, false)
	end

	-- intro
	TweenService:Create(window, SMOOTH, { GroupTransparency = 0 }):Play()
	TweenService:Create(windowScale, POP, { Scale = fitScale }):Play()

	return W
end

return Auth
