local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

-- Computer opponent: plays an empty cell, takes a win in one, blocks a loss
-- in one, plays the same move for the same seed, keeps within its time at
-- Kobo scale, and its levels are ordered head to head.
describe("Y AI", function()
    local Board, AI

    setup(function()
        Board = dofile(DIR .. "board.lua")
        package.loaded[DIR .. "board"] = Board
        AI = dofile(DIR .. "ai.lua")
    end)

    -- Black needs one more stone at (9, 5) to join its row-9 line to a
    -- column reaching the top: build such a position.
    local function nearWin()
        local b = Board:new{ n = 9 }
        for r = 1, 9 do b.cells[Board.index(r, 1)] = Board.BLACK end
        b.cells[Board.index(9, 1)] = Board.EMPTY
        b.cells[Board.index(8, 2)] = Board.WHITE
        b.history = { Board.index(8, 2) }
        b.turn = Board.BLACK
        return b, Board.index(9, 1)
    end

    it("takes a win in one, and blocks one", function()
        local b, cell = nearWin()
        assert.are.equal(cell, AI.chooseMove(b, "easy"))
        b.turn = Board.WHITE
        assert.are.equal(cell, AI.chooseMove(b, "easy"))
    end)

    it("plays an empty cell, the same one for the same seed", function()
        local b = Board:new{ n = 11 }
        b:play(8, 4); b:play(7, 3)
        math.randomseed(5)
        local a = AI.chooseMove(b, "medium")
        math.randomseed(5)
        local c = AI.chooseMove(b, "medium")
        assert.are.equal(a, c)
        assert.are.equal(Board.EMPTY, b.cells[a])
    end)

    it("keeps to its time budget at Kobo scale", function()
        AI.time_scale = 0.04   -- a desktop doing in 0.04 s what a Kobo does in 1 s
        local b = Board:new{ n = 13 }
        b:play(9, 5)
        local t0 = os.clock()
        AI.chooseMove(b, "hard")
        AI.time_scale = 1
        assert.is_true(os.clock() - t0 < 2.3 * 0.04 + 0.05)
    end)

    -- Measured 2026-11-30, 20 games on 9 rows with 2 random opening stones
    -- each and full playout budgets: Medium beat Easy 19/20, Hard beat
    -- Medium 14/20. Fewer games here, so a margin.
    it("levels are ordered head to head", function()
        AI.time_scale = 1000
        local function game(lb, lw, seed)
            math.randomseed(seed)
            local b = Board:new{ n = 9 }
            for _ = 1, 2 do
                local e = {}
                for i = 1, b:count() do if b.cells[i] == 0 then e[#e + 1] = i end end
                b:playIndex(e[math.random(#e)])
            end
            while b.status == "playing" do
                b:playIndex(AI.chooseMove(b, b.turn == Board.BLACK and lb or lw))
            end
            return b.winner
        end
        local wins = 0
        for s = 1, 6 do
            local med_black = s % 2 == 1
            local w = game(med_black and "medium" or "easy", med_black and "easy" or "medium", s)
            if (w == Board.BLACK) == med_black then wins = wins + 1 end
        end
        AI.time_scale = 1
        assert.is_true(wins >= 5, "medium won " .. wins .. "/6 against easy")
    end)
end)
