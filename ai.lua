-- ---------------------------------------------------------------------------
-- YAI — computer opponent for the game of Y.
--
-- The same method as hex.koplugin's AI, which measured it against an
-- alpha-beta search and kept it: Monte Carlo tree search with RAVE
-- (all-moves-as-first) statistics. Y suits playouts as Hex does: a full
-- board always has exactly one winner, so a playout is "fill the empty
-- cells at random, alternating colours, then see who has a group touching
-- the three sides". RAVE counts every cell a player ends up owning in a
-- playout as a sample for playing there first, so each playout says
-- something about dozens of moves.
--
-- Before searching, a move that wins at once is played, and a cell where
-- the opponent would win at once is blocked.
--
-- Pure Lua, nothing from KOReader. Budgets are playouts, capped by CPU time
-- (os.clock) so a slow e-reader still answers within a few seconds; the
-- time_scale knob lets specs reproduce a Kobo's playout counts.
-- ---------------------------------------------------------------------------

local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local Board = (package.loaded[_dir .. "board"]) or dofile(_dir .. "board.lua")

local EMPTY, BLACK = 0, 1
local random, sqrt, log, clock = math.random, math.sqrt, math.log, os.clock

local YAI = {}

YAI.LEVELS = {
    easy   = { playouts = 60,    max_time = 1.0 },
    medium = { playouts = 2500,  max_time = 2.0 },
    hard   = { playouts = 10000, max_time = 2.3 },
}
YAI.time_scale = 1

local RAVE_K  = 300     -- playouts after which a move's own stats outweigh RAVE
local EXPLORE = 0.25
-- A move gets a node of its own only once it has been tried EXPAND times:
-- the tree then holds about playouts / EXPAND nodes instead of one per
-- playout, each with its RAVE tables (memory matters on a 256 MB reader).
local EXPAND  = 4

-- Fills `cells` (a copy) at random from `to_move`; returns the winner.
-- `order` receives the cells filled, in order.
local function playout(cells, g, to_move, empties, order)
    local m = #empties
    local p = to_move
    for k = m, 1, -1 do
        local j = random(k)
        empties[k], empties[j] = empties[j], empties[k]
        local c = empties[k]
        cells[c] = p
        order[#order + 1] = c
        p = 3 - p
    end
    if Board.winningGroup(cells, g, BLACK) then return BLACK end
    return 2
end

local function newNode(to_move)
    return { to_move = to_move, n = 0, N = {}, W = {}, AN = {}, AW = {}, children = {} }
end

-- The move to try from `node` in position `cells`, or nil when it is full.
local function select(node, cells, count)
    local best, best_v
    local logn = log(node.n + 1)
    for c = 1, count do
        if cells[c] == EMPTY then
            local n, an = node.N[c] or 0, node.AN[c] or 0
            local v
            if n == 0 and an == 0 then
                v = 1.0 + random() * 1e-3
            else
                local q  = n > 0 and ((node.W[c] or 0) / n) or 0
                local aq = an > 0 and ((node.AW[c] or 0) / an) or q
                local beta = sqrt(RAVE_K / (3 * n + RAVE_K))
                v = (1 - beta) * q + beta * aq + EXPLORE * sqrt(logn / (n + 1))
            end
            if not best_v or v > best_v then best, best_v = c, v end
        end
    end
    return best
end

-- A cell where `player` wins at once, or nil.
local function winningCell(cells, g, player)
    for c = 1, g.count do
        if cells[c] == EMPTY then
            cells[c] = player
            local won = Board.winningGroup(cells, g, player) ~= nil
            cells[c] = EMPTY
            if won then return c end
        end
    end
    return nil
end
YAI.winningCell = winningCell

-- MCTS from (cells0, to_move). Returns the chosen cell and the playouts run.
function YAI.mcts(cells0, n, to_move, cfg)
    local g = Board.geometry(n)
    local count = g.count
    local root = newNode(to_move)
    local deadline = clock() + (cfg.max_time or 2) * YAI.time_scale
    local iter = 0
    local cells, path, order, empties = {}, {}, {}, {}
    while iter < (cfg.playouts or 2000) do
        if iter % 64 == 0 and iter > 0 and clock() > deadline then break end
        iter = iter + 1
        for i = 1, count do cells[i] = cells0[i] end
        local node = root
        local depth = 0
        for i = #order, 1, -1 do order[i] = nil end
        -- Selection / expansion: walk down while the children exist.
        local next_to_move = node.to_move
        while true do
            local m = select(node, cells, count)
            if not m then break end
            cells[m] = node.to_move
            depth = depth + 1
            path[depth] = node
            order[#order + 1] = m
            next_to_move = 3 - node.to_move
            local child = node.children[m]
            if not child then
                if (node.N[m] or 0) + 1 >= EXPAND then
                    node.children[m] = newNode(next_to_move)
                end
                break
            end
            node = child
        end
        for i = #path, depth + 1, -1 do path[i] = nil end
        local k = 0
        for i = 1, count do
            if cells[i] == EMPTY then k = k + 1; empties[k] = i end
        end
        for i = #empties, k + 1, -1 do empties[i] = nil end
        local winner = playout(cells, g, next_to_move, empties, order)
        -- Back-up: the move taken at each node, and RAVE for every later
        -- cell the same player ended up owning.
        for d = 1, depth do
            local nd = path[d]
            local p = nd.to_move
            local mv = order[d]
            nd.n = nd.n + 1
            nd.N[mv] = (nd.N[mv] or 0) + 1
            if winner == p then nd.W[mv] = (nd.W[mv] or 0) + 1 end
            local win = winner == p and 1 or 0
            for j = d, #order do
                local c = order[j]
                if cells[c] == p then
                    nd.AN[c] = (nd.AN[c] or 0) + 1
                    nd.AW[c] = (nd.AW[c] or 0) + win
                end
            end
        end
    end
    -- Most visited move; RAVE breaks ties.
    local best, best_n, best_a = nil, -1, -1
    for c = 1, count do
        if cells0[c] == EMPTY then
            local nn = root.N[c] or 0
            local a = (root.AN[c] or 0) > 0 and (root.AW[c] or 0) / root.AN[c] or 0
            if nn > best_n or (nn == best_n and a > best_a) then best, best_n, best_a = c, nn, a end
        end
    end
    return best, iter
end

-- The cell to play for the side to move.
function YAI.chooseMove(board, level)
    local cfg = type(level) == "table" and level or YAI.LEVELS[level] or YAI.LEVELS.medium
    local g = Board.geometry(board.n)
    local me = board.turn
    local win = winningCell(board.cells, g, me)
    if win then return win end
    local block = winningCell(board.cells, g, 3 - me)
    if block then return block end
    -- The first move of the game: near the middle, without searching.
    if #board.history == 0 then
        local r = math.floor(board.n * 2 / 3 + 0.5)
        return Board.index(r, math.floor((r + 1) / 2))
    end
    return (YAI.mcts(board.cells, board.n, me, cfg))
end

return YAI
