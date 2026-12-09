local Blitbuffer     = require("ffi/blitbuffer")
local Geom           = require("ui/geometry")
local GestureRange   = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager      = require("ui/uimanager")

local HexGrid = require("hex_grid")

local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local Board = (package.loaded[_dir .. "board"]) or dofile(_dir .. "board.lua")

local C_BG    = Blitbuffer.COLOR_WHITE
local C_LINE  = Blitbuffer.COLOR_GRAY_9
local C_INK   = Blitbuffer.COLOR_BLACK
local C_SUGGEST = Blitbuffer.COLOR_GRAY_9   -- cell of the suggested move
local C_CHAIN = Blitbuffer.COLOR_GRAY_B

-- ---------------------------------------------------------------------------
-- YBoardWidget — a triangle of pointy-top hexagons, row r holding r cells,
-- each row shifted half a cell left of the one below. The board's outline is
-- drawn thick: all three sides matter to both players. Black stones are
-- filled discs, White's white discs with a thick ring; the winning group is
-- shaded, the last stone carries a dot.
-- ---------------------------------------------------------------------------

local YBoardWidget = InputContainer:extend{
    suggestion   = nil,  -- { cell } marked by "Suggest a move", not played
    board        = nil,
    onCellAction = nil,   -- callback(r, c)
    max_width    = 300,
    max_height   = 300,
}

local SQ3 = math.sqrt(3)

function YBoardWidget:init()
    local n = self.board.n
    local s = math.min(self.max_width / (SQ3 * n + 0.4), self.max_height / (2 + 1.5 * (n - 1) + 0.4))
    s = math.max(6, math.floor(s))
    self.s, self.hw = s, s * SQ3 / 2
    self.pad = math.max(3, math.floor(s * 0.2))
    local w = math.ceil(SQ3 * s * n) + 2 * self.pad
    local h = math.ceil(s * (2 + 1.5 * (n - 1))) + 2 * self.pad
    self.dimen = Geom:new{ w = w, h = h }
    self.paint_rect = Geom:new{ x = 0, y = 0, w = w, h = h }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = function() return self.paint_rect end } },
    }
end

function YBoardWidget:getSize()
    return self.dimen
end

-- Centre of (r, c), widget-relative.
function YBoardWidget:center(r, c)
    local n, hw = self.board.n, self.hw
    return self.pad + hw * (2 * c - 1) + hw * (n - r), self.pad + self.s + (r - 1) * 1.5 * self.s
end

function YBoardWidget:cellAt(lx, ly)
    local n = self.board.n
    for r = 1, n do
        for c = 1, r do
            local cx, cy = self:center(r, c)
            if HexGrid.inside(lx, ly, cx, cy, self.s) then return r, c end
        end
    end
    return nil
end

function YBoardWidget:onTap(_, ges)
    if not (ges and ges.pos) then return false end
    local r, c = self:cellAt(ges.pos.x - self.paint_rect.x, ges.pos.y - self.paint_rect.y)
    if r and self.onCellAction then self.onCellAction(r, c) end
    return true
end

function YBoardWidget:refresh(parent)
    UIManager:setDirty(parent or self, function()
        local p = self.paint_rect
        return "ui", Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h }
    end)
end

-- Hex direction (hex_grid numbering: 1 E, 2 SE, 3 SW, 4 W, 5 NW, 6 NE) to
-- the neighbour's (dr, dc) on this triangle.
local DIR_STEP = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, -1 }, { -1, -1 }, { -1, 0 } }

function YBoardWidget:paintTo(bb, x, y)
    self.paint_rect = Geom:new{ x = x, y = y, w = self.dimen.w, h = self.dimen.h }
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, C_BG)
    local board, n, s = self.board, self.board.n, self.s
    -- Display setting: thick grid lines (game_display.lua, loaded by the screen).
    local lineWidth = require("game_display").lineWidth
    local lw = lineWidth(math.max(1, math.floor(s * 0.05)))
    local thick = lineWidth(math.max(3, math.floor(s * 0.16)))
    for r = 1, n do
        for c = 1, r do
            local cx, cy = self:center(r, c)
            local i = Board.index(r, c)
            local fill = board:isChainCell(i) and C_CHAIN
                or (self.suggestion and self.suggestion.cell == i and C_SUGGEST) or C_BG
            HexGrid.paintCell(bb, x + cx, y + cy, s, fill, C_LINE, lw)
        end
    end
    for r = 1, n do
        for c = 1, r do
            local cx, cy = self:center(r, c)
            for d = 1, 6 do
                local rr, cc = r + DIR_STEP[d][1], c + DIR_STEP[d][2]
                if rr < 1 or rr > n or cc < 1 or cc > rr then
                    HexGrid.paintEdge(bb, x + cx, y + cy, s, d, thick, C_INK)
                end
            end
        end
    end
    local rad = math.floor(self.hw * 0.74)
    local ring = math.max(2, math.floor(rad * 0.22))
    local last = board:lastCell()
    for r = 1, n do
        for c = 1, r do
            local i = Board.index(r, c)
            local v = board.cells[i]
            if v ~= Board.EMPTY then
                local cx, cy = self:center(r, c)
                local px, py = math.floor(x + cx + 0.5), math.floor(y + cy + 0.5)
                if v == Board.BLACK then
                    bb:paintCircle(px, py, rad, C_INK)
                else
                    bb:paintCircle(px, py, rad, C_BG)
                    bb:paintCircle(px, py, rad, C_INK, ring)
                end
                if i == last then
                    bb:paintCircle(px, py, math.max(2, math.floor(rad * 0.25)),
                        v == Board.BLACK and C_BG or C_INK)
                end
            elseif self.suggestion and self.suggestion.cell == i then
                -- Suggested move: a grey cell with a small target ring
                -- (a full-size ring would read as a White stone).
                local cx, cy = self:center(r, c)
                local px, py = math.floor(x + cx + 0.5), math.floor(y + cy + 0.5)
                bb:paintCircle(px, py, math.floor(rad * 0.45), C_INK, math.max(2, math.floor(ring * 0.6)))
            end
        end
    end
end

return YBoardWidget
