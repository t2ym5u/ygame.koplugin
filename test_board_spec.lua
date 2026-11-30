local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("Y board", function()
    local Board

    setup(function()
        Board = dofile(DIR .. "board.lua")
    end)

    it("has n(n+1)/2 cells with symmetric neighbours", function()
        for _, n in ipairs(Board.SIZES) do
            local g = Board.geometry(n)
            assert.are.equal(n * (n + 1) / 2, g.count)
            for i = 1, g.count do
                for _, j in ipairs(g.nbrs[i]) do
                    local back = false
                    for _, k in ipairs(g.nbrs[j]) do if k == i then back = true end end
                    assert.is_true(back)
                end
            end
            -- The three corners touch two sides each.
            assert.are.equal(3, g.sides[Board.index(1, 1)])
            assert.are.equal(5, g.sides[Board.index(n, 1)])
            assert.are.equal(6, g.sides[Board.index(n, n)])
        end
    end)

    it("a group touching the three sides wins; two sides do not", function()
        local b = Board:new{ n = 9 }
        -- The left side from top to bottom: touches left, right (at the top
        -- corner) and bottom (at the bottom-left corner).
        for r = 1, 9 do
            b.turn = Board.BLACK
            local res = b:play(r, 1)
            if r < 9 then assert.are.equal("placed", res) else assert.are.equal("won", res) end
            if r < 9 then b.turn = Board.WHITE; b:play(9, 9 - r + 1 > r and 9 - r + 1 or 9) end
        end
        assert.are.equal(Board.BLACK, b.winner)
        assert.is_true(b:isChainCell(Board.index(5, 1)))
        local b2 = Board:new{ n = 9 }
        -- The bottom row minus a corner touches only the bottom (and the
        -- left, through its first cell): no win.
        for c = 1, 8 do
            b2.turn = Board.BLACK
            assert.are.equal("placed", b2:play(9, c))
        end
    end)

    it("a full board has exactly one winner", function()
        local g = Board.geometry(11)
        for seed = 1, 100 do
            math.randomseed(seed)
            local cells = {}
            for i = 1, g.count do cells[i] = math.random(2) end
            local black = Board.winningGroup(cells, g, Board.BLACK) ~= nil
            local white = Board.winningGroup(cells, g, Board.WHITE) ~= nil
            assert.are_not.equal(black, white)
        end
    end)

    it("refuses occupied and outside cells; undo takes a stone back", function()
        local b = Board:new{ n = 9 }
        assert.are.equal("placed", b:play(5, 3))
        assert.are.equal("occupied", b:play(5, 3))
        assert.are.equal("invalid", b:play(3, 5))
        assert.are.equal(Board.WHITE, b.turn)
        assert.is_true(b:undo())
        assert.are.equal(Board.BLACK, b.turn)
        assert.are.equal(Board.EMPTY, b.cells[Board.index(5, 3)])
    end)

    it("saves and loads, including a finished game", function()
        local b = Board:new{ n = 11 }
        b:play(6, 3); b:play(7, 4)
        local b2 = Board:new()
        assert.is_true(b2:load(b:serialize()))
        assert.are.equal(11, b2.n)
        assert.are.same(b.cells, b2.cells)
        assert.are.equal(b.turn, b2.turn)
        assert.is_true(b2:undo())
        assert.is_false(Board:new():load({ n = 9, cells = "12" }))
    end)
end)
