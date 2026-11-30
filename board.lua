-- ---------------------------------------------------------------------------
-- YBoard — rules of the game of Y on a triangle of n rows.
--
-- Row r (1..n) has r cells, c = 1..r. Cells are kept in one flat array,
-- index i = r * (r - 1) / 2 + c, because the AI copies the position
-- thousands of times a second. Each cell touches up to six others:
--   (r-1, c-1) (r-1, c)
--   (r, c-1)            (r, c+1)
--   (r+1, c)   (r+1, c+1)
-- The three sides are c = 1 (left), c = r (right) and r = n (bottom); a
-- corner is on two sides.
--
-- Black (1) and White (2) take turns placing a stone; Black starts. A
-- player wins with a group of stones touching all three sides. As in Hex, a
-- full board always has exactly one winner, so there is no draw.
-- ---------------------------------------------------------------------------

local EMPTY, BLACK, WHITE = 0, 1, 2

local SIZES = { 9, 11, 13 }
local DEFAULT_N = 11

local Board = {}
Board.__index = Board

local function index(r, c) return math.floor(r * (r - 1) / 2) + c end

-- Per size: coordinates of each cell, neighbour lists, side bits
-- (1 left, 2 right, 4 bottom).
local geo_cache = {}
local function geometry(n)
    local g = geo_cache[n]
    if g then return g end
    local rc, nbrs, sides = {}, {}, {}
    for r = 1, n do
        for c = 1, r do
            local i = index(r, c)
            rc[i] = { r, c }
            local s = 0
            if c == 1 then s = s + 1 end
            if c == r then s = s + 2 end
            if r == n then s = s + 4 end
            sides[i] = s
            local list = {}
            for _, d in ipairs({ { -1, -1 }, { -1, 0 }, { 0, -1 }, { 0, 1 }, { 1, 0 }, { 1, 1 } }) do
                local rr, cc = r + d[1], c + d[2]
                if rr >= 1 and rr <= n and cc >= 1 and cc <= rr then list[#list + 1] = index(rr, cc) end
            end
            nbrs[i] = list
        end
    end
    g = { n = n, count = math.floor(n * (n + 1) / 2), rc = rc, nbrs = nbrs, sides = sides }
    geo_cache[n] = g
    return g
end
Board.geometry = geometry
Board.index = index

-- Does `player` have a group touching all three sides? Returns the cells of
-- that group, or nil. `cells` is a flat array (the board's, or a playout's).
local function winningGroup(cells, g, player)
    local seen = {}
    for i = 1, g.count do
        if cells[i] == player and not seen[i] and g.sides[i] ~= 0 then
            local stack, group = { i }, {}
            local left, right, bottom = false, false, false
            seen[i] = true
            while #stack > 0 do
                local k = table.remove(stack)
                group[#group + 1] = k
                local s = g.sides[k]
                if s % 2 == 1 then left = true end
                if s % 4 >= 2 then right = true end
                if s >= 4 then bottom = true end
                for _, nb in ipairs(g.nbrs[k]) do
                    if cells[nb] == player and not seen[nb] then
                        seen[nb] = true
                        stack[#stack + 1] = nb
                    end
                end
            end
            if left and right and bottom then return group end
        end
    end
    return nil
end
Board.winningGroup = winningGroup

function Board:new(opts)
    opts = opts or {}
    local n = opts.n or DEFAULT_N
    local ok = false
    for _, s in ipairs(SIZES) do if s == n then ok = true end end
    if not ok then n = DEFAULT_N end
    local g = geometry(n)
    local b = setmetatable({
        n       = n,
        cells   = {},
        turn    = BLACK,
        status  = "playing",
        winner  = nil,
        chain   = nil,     -- set of the winning group's cells
        history = {},
    }, self)
    for i = 1, g.count do b.cells[i] = EMPTY end
    return b
end

function Board:count()
    return geometry(self.n).count
end

-- Plays at cell index i. Returns "placed", "won", "occupied", "invalid" or
-- "over".
function Board:playIndex(i)
    if self.status ~= "playing" then return "over" end
    if type(i) ~= "number" or i < 1 or i > self:count() then return "invalid" end
    if self.cells[i] ~= EMPTY then return "occupied" end
    local p = self.turn
    self.cells[i] = p
    self.history[#self.history + 1] = i
    local group = winningGroup(self.cells, geometry(self.n), p)
    if group then
        self.status, self.winner = "won", p
        self.chain = {}
        for _, k in ipairs(group) do self.chain[k] = true end
        return "won"
    end
    self.turn = 3 - p
    return "placed"
end

function Board:play(r, c)
    if r < 1 or r > self.n or c < 1 or c > r then return "invalid" end
    return self:playIndex(index(r, c))
end

function Board:undo()
    local i = table.remove(self.history)
    if not i then return false end
    self.turn = self.cells[i]
    self.cells[i] = EMPTY
    self.status, self.winner, self.chain = "playing", nil, nil
    return true
end

function Board:lastCell()
    return self.history[#self.history]
end

function Board:isChainCell(i)
    return self.chain ~= nil and self.chain[i] == true
end

function Board:serialize()
    return {
        n       = self.n,
        cells   = table.concat(self.cells, ""),
        turn    = self.turn,
        history = table.concat(self.history, ","),
    }
end

function Board:load(data)
    if type(data) ~= "table" or type(data.cells) ~= "string" then return false end
    local b = Board:new{ n = data.n }
    if #data.cells ~= b:count() then return false end
    for i = 1, b:count() do
        local v = tonumber(data.cells:sub(i, i))
        if v ~= EMPTY and v ~= BLACK and v ~= WHITE then return false end
        b.cells[i] = v
    end
    for v in (data.history or ""):gmatch("[^,]+") do b.history[#b.history + 1] = tonumber(v) end
    b.turn = (data.turn == WHITE) and WHITE or BLACK
    for p = BLACK, WHITE do
        local group = winningGroup(b.cells, geometry(b.n), p)
        if group then
            b.status, b.winner, b.chain = "won", p, {}
            for _, k in ipairs(group) do b.chain[k] = true end
        end
    end
    for k, v in pairs(b) do self[k] = v end
    setmetatable(self, Board)
    return true
end

Board.EMPTY, Board.BLACK, Board.WHITE = EMPTY, BLACK, WHITE
Board.SIZES, Board.DEFAULT_N = SIZES, DEFAULT_N

return Board
