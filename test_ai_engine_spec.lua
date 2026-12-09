local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

-- The search's own parts: its fast win test agrees with board.lua's, Hard
-- keeps its tree between moves only while stones were just added, and the
-- tree stops growing at its memory cap.
describe("Y AI engine", function()
    local Board, AI

    setup(function()
        Board = dofile(DIR .. "board.lua")
        package.loaded[DIR .. "board"] = Board
        AI = dofile(DIR .. "ai.lua")
    end)

    it("decides a full board's winner as board.lua does", function()
        math.randomseed(11)
        for _, n in ipairs(Board.SIZES) do
            local g = Board.geometry(n)
            for _ = 1, 300 do
                local cells = {}
                for i = 1, g.count do cells[i] = math.random(2) end
                assert.are.equal(Board.winningGroup(cells, g, Board.BLACK) ~= nil,
                                 AI._blackWins(cells, n))
            end
        end
    end)

    it("Hard reuses its tree after two moves, not after an undo", function()
        local b = Board:new{ n = 9 }
        b:play(6, 3); b:play(5, 2)
        math.randomseed(3)
        local cfg = { playouts = 3000, max_time = 100, reuse = true }
        local m = AI.mcts(b.cells, b.n, b.turn, cfg)
        b:playIndex(m)
        -- The opponent's reply: the cell the tree explored most under it.
        local root = AI._lastTree().root
        local kid
        for k = 1, #root.moves do if root.moves[k] == m then kid = root.kids[k] end end
        assert.is_truthy(kid)
        local best, bn = nil, -1
        for k = 1, #kid.moves do
            if kid.N[k] > bn then best, bn = k, kid.N[k] end
        end
        local reply_node = kid.kids[best]
        assert.is_truthy(reply_node)
        local held = reply_node.total
        b:playIndex(kid.moves[best])
        AI.mcts(b.cells, b.n, b.turn, cfg)
        assert.are.equal(reply_node, AI._lastTree().root)
        assert.is_true(reply_node.total > held)
        -- An undo empties a cell: a fresh tree.
        b:undo(); b:undo(); b:undo()
        AI.mcts(b.cells, b.n, b.turn, cfg)
        assert.are_not.equal(reply_node, AI._lastTree().root)
    end)

    it("stops growing the tree at its cap", function()
        local b = Board:new{ n = 13 }
        b:play(9, 5)
        math.randomseed(4)
        AI.mcts(b.cells, b.n, b.turn, { playouts = 4000, max_time = 100, reuse = true,
                                        max_entries = 2000 })
        local function entries(node)
            local t = #node.moves
            for _, kid in pairs(node.kids) do t = t + entries(kid) end
            return t
        end
        -- The root, plus the nodes made until the cap: one node over at most.
        local root = AI._lastTree().root
        assert.is_true(entries(root) <= 2000 + 2 * #root.moves)
    end)

    -- Hard keeps several MB of tree between moves; closing the game drops it
    -- (the screen's onCloseWidget calls releaseTree), or it stayed in memory.
    it("drops the kept tree on releaseTree", function()
        local b = Board:new{ n = 9 }
        math.randomseed(5)
        AI.mcts(b.cells, b.n, b.turn, { playouts = 500, max_time = 100, reuse = true })
        assert.is_table(AI._lastTree())
        AI.releaseTree()
        assert.is_nil(AI._lastTree())
    end)
end)
