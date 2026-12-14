'use strict';
// #5293 (Schtenk): at a first login most of the guide window's text stayed blank until a tab switch set it
// again. The #4560 fix set a string's text again a frame after its addon-shipped face was first used, but behind
// the login's loading screen the face may still not be loaded a frame on. Here a face loads only once the loading
// screen has gone and a frame has passed: a string that took it behind the loading screen is set again after.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

test('#5293: a string that took an addon face behind the loading screen is set again once it has gone', () => {
	const [out] = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		script: `
local T = Polestar.Theme
local gone -- when the loading screen went
local drawn = {}
-- A face is loaded a frame after the loading screen went.
local function loaded() return gone ~= nil and stub.now > gone end
local fs = UIParent:CreateFontString()
local setText = fs.SetText
fs.SetText = function(self, text, ...)
	setText(self, text, ...)
	drawn[self] = loaded() and text or ""
end
stub.fire("PLAYER_LOGIN")
T.SetFace(fs, "Interface\\\\AddOns\\\\Polestar\\\\Media\\\\Fonts\\\\FiraSans-Medium.ttf", 12, "")
fs:SetText("Innkeeper Heather")
stub.advance(0.1)
stub.fire("PLAYER_ENTERING_WORLD", true, false)
stub.advance(0.1)
local behind = drawn[fs]
gone = stub.now
stub.fire("LOADING_SCREEN_DISABLED")
stub.advance(0.1)
stub.advance(1.5)
emit({ behind = behind, after = drawn[fs] })`,
	}).emitted;
	assert.equal(out.behind, '', 'behind the loading screen the string stands blank, even a frame on');
	assert.equal(out.after, 'Innkeeper Heather', 'once the loading screen has gone it is set again and draws');
});

test('#6380: a deferred FontString on a hidden window shown after loading is re-set, and early fonted strings are not re-set twice', () => {
	const [out] = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		script: `
local T = Polestar.Theme
local readyAt
local drawn, sets = {}, {}
local function loaded() return readyAt ~= nil and stub.now > readyAt end
local function watch(fs)
	local setText = fs.SetText
	sets[fs] = 0
	fs.SetText = function(self, text, ...)
		sets[self] = (sets[self] or 0) + 1
		setText(self, text, ...)
		drawn[self] = loaded() and text or ""
	end
end

Polestar.Set("ui.font", "game")
local win = CreateFrame("Frame", nil, UIParent)
win:Hide()
local deferred = win:CreateFontString()
T.Font(deferred, "body")
watch(deferred)
deferred:SetText("Defias Trappers and Smugglers")

local win2 = CreateFrame("Frame", nil, UIParent)
win2:Hide()
local deferred2 = win2:CreateFontString()
T.Font(deferred2, "body")
watch(deferred2)
deferred2:SetText("Along the way")

local early = UIParent:CreateFontString()
T.Font(early, "body")
watch(early)
early:SetText("Westfall")

local hidden = CreateFrame("Frame", nil, UIParent)
hidden:Hide()
local hiddenFs = hidden:CreateFontString()
T.Font(hiddenFs, "body")
watch(hiddenFs)
hiddenFs:SetText("Stay hidden")

local box = CreateFrame("EditBox", nil, UIParent)
T.Font(box, "body")
watch(box)
box:SetText("search text")

stub.fire("PLAYER_LOGIN")
-- Switch to an addon-shipped font while behind the loading screen: early takes
-- it immediately, while deferred, deferred2 and hiddenFs wait in D.staleFont.
Polestar.Set("ui.font", "opensans")
stub.advance(0.1)
stub.fire("PLAYER_ENTERING_WORLD", true, false)
stub.advance(0.1)

readyAt = stub.now + 0.3
stub.fire("LOADING_SCREEN_DISABLED")
-- Show the first deferred window right after loading ends (same frame, before fonts load).
win:Show()
local rightAfterShow = drawn[deferred]
local earlyBefore = sets[early]
local hiddenBefore = sets[hiddenFs]
local boxBefore = sets[box]

-- First post-loading frame: Fonts.afterLoading runs once and Fonts.again marks the font ready.
stub.advance(0.05, 0.05)
local earlyDelta = sets[early] - earlyBefore
local hiddenDelta = sets[hiddenFs] - hiddenBefore
local boxDelta = sets[box] - boxBefore

-- Second deferred window shows after Fonts.ready[path] is already true, still before the font loads:
-- only Fonts.afterLoading scanning visible fonted strings rescues it.
win2:Show()
local rightAfterShow2 = drawn[deferred2]

stub.advance(3.5)
emit({
	rightAfterShow = rightAfterShow,
	rightAfterShow2 = rightAfterShow2,
	afterDeferred = drawn[deferred],
	afterDeferred2 = drawn[deferred2],
	afterEarly = drawn[early],
	earlyDelta = earlyDelta,
	hiddenDelta = hiddenDelta,
	boxDelta = boxDelta,
})`,
	}).emitted;
	assert.equal(out.rightAfterShow, '', 'on the loading-end frame itself the deferred string is still blank');
	assert.equal(out.rightAfterShow2, '', 'on show before the font settles, the second deferred string is still blank');
	assert.equal(out.afterDeferred, 'Defias Trappers and Smugglers', 'deferred FontString shown after loading gets re-set and draws');
	assert.equal(out.afterDeferred2, 'Along the way', 'deferred FontString shown after Fonts.ready is set still gets re-set by Fonts.afterLoading');
	assert.equal(out.afterEarly, 'Westfall', 'early FontString draws after loading');
	assert.equal(out.earlyDelta, 2, 'early + fonted string is re-set once (2 SetText calls), not twice, per afterLoading pass');
	assert.equal(out.hiddenDelta, 0, 'hidden non-early fonted string is not touched by afterLoading');
	assert.equal(out.boxDelta, 0, 'EditBox in fonted is never re-set by afterLoading');
});

test('#6380: a FontString created after loading ends still queues when the font was touched behind the loading screen', () => {
	const [out] = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		script: `
local T = Polestar.Theme
local FONT = "Interface\\\\AddOns\\\\Polestar\\\\Media\\\\Fonts\\\\OpenSans-Regular.ttf"
local gone
local drawn = {}
local function loaded() return gone ~= nil and stub.now > gone end
local function watch(fs)
	local setText = fs.SetText
	fs.SetText = function(self, text, ...)
		setText(self, text, ...)
		drawn[self] = loaded() and text or ""
	end
end

stub.fire("PLAYER_LOGIN")
local early = UIParent:CreateFontString()
T.SetFace(early, FONT, 12, "")
early:SetText("Westfall")
-- Fonts.again runs while still behind the loading screen; it must NOT mark FONT ready yet.
stub.advance(0.1)
stub.fire("PLAYER_ENTERING_WORLD", true, false)
stub.advance(0.1)

gone = stub.now
stub.fire("LOADING_SCREEN_DISABLED")
-- First render right after loading creates a new FontString using FONT directly.
local row = UIParent:CreateFontString()
watch(row)
T.SetFace(row, FONT, 12, "")
row:SetText("Kill Defias Smuggler 1/15")
local atRender = drawn[row]

stub.advance(0.1)
emit({ atRender = atRender, after = drawn[row] })`,
	}).emitted;
	assert.equal(out.atRender, '', 'on the loading-end frame itself the newly created row stands blank');
	assert.equal(out.after, 'Kill Defias Smuggler 1/15', 'next frame re-sets the row because the font was not marked ready behind the loading screen');
});

test('#6380: a heavy first-frame hitch (>1s) still gets a later settle pass', () => {
	const [out] = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		script: `
local T = Polestar.Theme
local FONT = "Interface\\\\AddOns\\\\Polestar\\\\Media\\\\Fonts\\\\OpenSans-Regular.ttf"
local readyAt
local drawn = {}
local function loaded() return readyAt ~= nil and stub.now > readyAt end
local fs = UIParent:CreateFontString()
local setText = fs.SetText
fs.SetText = function(self, text, ...)
	setText(self, text, ...)
	drawn[self] = loaded() and text or ""
end

stub.fire("PLAYER_LOGIN")
T.SetFace(fs, FONT, 12, "")
fs:SetText("Defias Trappers and Smugglers")
stub.advance(0.1)
stub.fire("PLAYER_ENTERING_WORLD", true, false)
stub.advance(0.1)

readyAt = stub.now + 1.15
stub.fire("LOADING_SCREEN_DISABLED")
-- A single 1.1s hitch frame fires both the 0s and 1s timers before fonts settle.
stub.advance(1.1, 1.1)
local afterHitch = drawn[fs]

-- The later settle pass (3s) runs after the hitch clears and draws the text.
stub.advance(2.5)
emit({ afterHitch = afterHitch, afterFinal = drawn[fs] })`,
	}).emitted;
	assert.equal(out.afterHitch, '', 'during the 1.1s first-frame hitch the font is not ready yet');
	assert.equal(out.afterFinal, 'Defias Trappers and Smugglers', 'a later settle pass after the hitch re-sets the string and draws');
});
