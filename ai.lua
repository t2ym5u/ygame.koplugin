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
-- The search itself is hex's (ported 2026-12-09, measured stronger at
-- equal time): each node keeps dense arrays over its legal moves instead of
-- tables indexed by cell, RAVE is weighted by hex's schedule with a prior,
-- and Hard keeps the subtree of the moves actually played for its next
-- search.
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
local INF = math.huge
local random, sqrt, log, clock = math.random, math.sqrt, math.log, os.clock

local YAI = {}

--   explore  overrides EXPLORE below. Easy's wider exploration keeps it
--            as weak as before the port (measured 2026-12-09: 221-199
--            against the old Easy on 11 rows; with hex's 0.05 the same 60
--            playouts lost 83-127).
--   reuse    keep the search tree between moves: the subtree under the
--            moves played since (ours, then the opponent's reply) still
--            holds its playouts, so the next search starts with them. Hard
--            only.
YAI.LEVELS = {
    easy   = { playouts = 60,    max_time = 1.0, explore = 0.4 },
    medium = { playouts = 2500,  max_time = 2.0 },
    hard   = { playouts = 10000, max_time = 2.3, reuse = true },
}
YAI.time_scale = 1

-- hex's tuning: RAVE weighs as much as a move's own stats at RAVE_K
-- visits; a move gets a node of its own once tried EXPAND_AT times (the
-- tree then holds a fraction of the playouts as nodes: memory matters on a
-- 256 MB reader).
local RAVE_K    = 600
local EXPLORE   = 0.05
local EXPAND_AT = 3
-- The tree stops growing once its nodes hold MAX_ENTRIES moves in all
-- (five numbers each): about 8 MB of Lua heap. Without it, Hard's 10 000
-- playouts on 13 rows built a 14 MB tree, kept between moves.
local MAX_ENTRIES = 150000
-- The clock is read every CHECK_EVERY playouts: about 0.03 s of a Kobo's
-- time on 13 rows.
local CHECK_EVERY = 64

local ok_tnew, tnew = pcall(require, "table.new")
if not ok_tnew then tnew = function() return {} end end

-- Per size: the geometry plus scratch arrays for the win test.
local tables_cache = {}
local function getTables(n)
    local t = tables_cache[n]
    if t then return t end
    local g = Board.geometry(n)
    t = { g = g, count = g.count, nbrs = g.nbrs, sides = g.sides, stamp = {}, stamp_n = 0,
          stack = {}, left = {}, union = {} }
    for i = 1, g.count do t.stamp[i] = 0 end
    -- union[mask * 8 + side + 1]: the side bits (1, 2, 4) of a group once
    -- it reaches a cell, without bit operations.
    for mask = 0, 7 do
        for sd = 0, 7 do
            local u = 0
            for b = 0, 2 do
                local v = 2 ^ b
                if math.floor(mask / v) % 2 == 1 or math.floor(sd / v) % 2 == 1 then u = u + v end
            end
            t.union[mask * 8 + sd + 1] = u
        end
    end
    -- Every winning group touches the left side: the search starts there.
    for r = 1, n do t.left[#t.left + 1] = Board.index(r, 1) end
    tables_cache[n] = t
    return t
end

-- Does Black own a group touching the three sides? On a full board "not
-- Black" means White.
local function blackWins(cells, t)
    local stamp, stack, nbrs, sides, left, union = t.stamp, t.stack, t.nbrs, t.sides, t.left, t.union
    t.stamp_n = t.stamp_n + 1
    local s = t.stamp_n
    for a = 1, #left do
        local i0 = left[a]
        if cells[i0] == BLACK and stamp[i0] ~= s then
            stamp[i0] = s
            stack[1] = i0
            local top, mask = 1, 0
            while top > 0 do
                local i = stack[top]
                top = top - 1
                mask = union[mask * 8 + sides[i] + 1]
                if mask == 7 then return true end
                local nb = nbrs[i]
                for k = 1, #nb do
                    local j = nb[k]
                    if cells[j] == BLACK and stamp[j] ~= s then
                        stamp[j] = s
                        top = top + 1
                        stack[top] = j
                    end
                end
            end
        end
    end
    return false
end
YAI._blackWins = function(cells, n) return blackWins(cells, getTables(n)) end

-- Fills empt[1..m] in random order from `to_move`; returns the winner.
local function playout(cells, t, empt, m, to_move)
    for k = m, 1, -1 do
        local j = random(k)
        local c = empt[j]
        empt[j] = empt[k]
        empt[k] = c
        cells[c] = to_move
        to_move = 3 - to_move
    end
    return blackWins(cells, t) and BLACK or 2
end

local function newNode(cells, count, to_move)
    local m = 0
    for i = 1, count do
        if cells[i] == EMPTY then m = m + 1 end
    end
    local moves = tnew(m, 0)
    local N, W, AN, AW = tnew(m, 0), tnew(m, 0), tnew(m, 0), tnew(m, 0)
    m = 0
    for i = 1, count do
        if cells[i] == EMPTY then
            m = m + 1
            moves[m], N[m], W[m], AN[m], AW[m] = i, 0, 0, 0, 0
        end
    end
    return { moves = moves, N = N, W = W, AN = AN, AW = AW, kids = {},
             total = 0, to_move = to_move }
end

-- hex's selection: real and RAVE values both start from a 0.5 prior, and
-- RAVE's weight fades as the move's own visits grow.
local function selectMove(node, rave_k, explore)
    local N, W, AN, AW = node.N, node.W, node.AN, node.AW
    local logt = log(node.total + 1)
    local best, best_v = 1, -INF
    for k = 1, #node.moves do
        local nk, an = N[k], AN[k]
        local q  = (W[k] + 0.5) / (nk + 1)
        local qa = (AW[k] + 0.5) / (an + 1)
        local beta = an / (an + nk + an * nk / rave_k + 1)
        local v = (1 - beta) * q + beta * qa + explore * sqrt(logt / (nk + 1))
        if v > best_v then best, best_v = k, v end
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

-- The tree of the last search with reuse on, and the position at its root.
local last_tree = nil
-- For the specs only.
YAI._lastTree = function() return last_tree end

-- The node of the last tree for the position cells0 (to_move to play), or
-- nil. Only stones added since are allowed: an undo or a new game changes
-- or empties a cell, and the old tree no longer applies.
local function reusableNode(cells0, count, to_move)
    local lt = last_tree
    if not lt or lt.count ~= count then return nil end
    local added, left = {}, 0
    for i = 1, count do
        local was, now = lt.cells[i], cells0[i]
        if was ~= now then
            if was ~= EMPTY then return nil end
            added[i] = now
            left = left + 1
        end
    end
    -- Walk down one stone at a time, each one the move of the node's side
    -- to play; every step needs a subtree the last search already built.
    local node = lt.root
    while left > 0 do
        local nxt = nil
        for k = 1, #node.moves do
            local c = node.moves[k]
            if added[c] == node.to_move then
                nxt = node.kids[k]
                added[c], left = nil, left - 1
                break
            end
        end
        if not nxt then return nil end
        node = nxt
    end
    if node.to_move ~= to_move then return nil end
    return node
end

-- The moves held by the nodes of the tree under `node`.
local function treeEntries(node)
    local total = #node.moves
    for _, kid in pairs(node.kids) do total = total + treeEntries(kid) end
    return total
end

-- MCTS from (cells0, to_move). Returns the chosen cell and the playouts run.
function YAI.mcts(cells0, n, to_move, cfg)
    local t = getTables(n)
    local count = t.count
    local budget   = cfg.playouts or 2000
    local deadline = clock() + (cfg.max_time or 2) * YAI.time_scale
    local rave_k   = cfg.rave_k or RAVE_K
    local explore  = cfg.explore or EXPLORE

    local root = cfg.reuse and reusableNode(cells0, count, to_move) or nil
    local entries = root and treeEntries(root) or 0
    root = root or newNode(cells0, count, to_move)
    local max_entries = cfg.max_entries or MAX_ENTRIES
    local expand_at = cfg.expand_at or EXPAND_AT
    if cfg.reuse then
        local snap = {}
        for i = 1, count do snap[i] = cells0[i] end
        last_tree = { count = count, cells = snap, root = root }
    else
        last_tree = nil
    end
    if #root.moves == 0 then return nil, 0 end
    if #root.moves == 1 then return root.moves[1], 0 end

    local cells, empt = {}, {}
    local path_nodes, path_k = {}, {}
    local iter = 0
    while iter < budget do
        iter = iter + 1
        if iter % CHECK_EVERY == 0 and clock() > deadline then break end

        for i = 1, count do cells[i] = cells0[i] end
        -- Descend.
        local node, depth = root, 0
        local mover = to_move
        while true do
            local k = selectMove(node, rave_k, explore)
            depth = depth + 1
            path_nodes[depth], path_k[depth] = node, k
            cells[node.moves[k]] = mover
            mover = 3 - mover
            local kid = node.kids[k]
            if not kid then
                if node.N[k] + 1 >= expand_at and #node.moves > 1
                   and entries < max_entries then
                    kid = newNode(cells, count, mover)
                    node.kids[k] = kid
                    entries = entries + #kid.moves
                end
                break
            end
            if #kid.moves == 0 then break end
            node = kid
        end
        -- Play out.
        local m = 0
        for i = 1, count do
            if cells[i] == EMPTY then m = m + 1; empt[m] = i end
        end
        local winner = playout(cells, t, empt, m, mover)
        -- Back up real and all-moves-as-first statistics: every move of the
        -- node that its side ended up owning.
        for d = 1, depth do
            local nd, k = path_nodes[d], path_k[d]
            local me = nd.to_move
            local win = (winner == me) and 1 or 0
            nd.total = nd.total + 1
            nd.N[k] = nd.N[k] + 1
            nd.W[k] = nd.W[k] + win
            local moves, AN, AW = nd.moves, nd.AN, nd.AW
            for j = 1, #moves do
                if cells[moves[j]] == me then
                    AN[j] = AN[j] + 1
                    AW[j] = AW[j] + win
                end
            end
        end
    end

    -- Most visited move; RAVE value breaks ties (it matters on tiny budgets).
    local best, bn, bq = nil, -1, -1
    for k = 1, #root.moves do
        local nk = root.N[k]
        local qa = (root.AW[k] + 0.5) / (root.AN[k] + 1)
        if nk > bn or (nk == bn and qa > bq) then
            best, bn, bq = root.moves[k], nk, qa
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

-- The tree kept between Hard's moves (several MB on a large board) is only
-- worth keeping while the game is open: the screen drops it when it closes,
-- or it would stay in memory, the module staying loaded, until the next game.
function YAI.releaseTree()
    last_tree = nil
end

return YAI
