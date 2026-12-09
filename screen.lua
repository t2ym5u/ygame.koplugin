-- ---------------------------------------------------------------------------
-- YScreen — full-screen UI for the game of Y, 9 / 11 / 13 rows
-- ---------------------------------------------------------------------------

local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local FrameContainer  = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local _               = require("i18n")
local T               = require("ffi/util").template

local BoardZoom   = require("board_zoom")
local MenuHelper  = require("menu_helper")
local ScreenBase  = require("screen_base")

local YBoard       = lrequire("board")
local YAI          = lrequire("ai")
local YBoardWidget = lrequire("board_widget")

local GAME_RULES_EN = _([[
Y — Rules

Two players take turns placing one stone on any empty cell of the triangle. Black moves first.

• Each cell touches up to six others.
• Connect all three sides of the triangle with one group of your stones touching each other. A corner cell counts for both of its sides.
• There is no draw: once the board is full, exactly one player has such a group.

Moving first is an advantage: against the computer, you can choose to play White (menu: Play as).]])

local GAME_RULES_FR = [[
Y — Règles

Les deux joueurs posent à tour de rôle une pierre sur une case vide du triangle. Les Noirs commencent.

• Chaque case touche jusqu'à six voisines.
• Reliez les trois côtés du triangle avec un seul groupe de pierres qui se touchent. Une case d'angle compte pour ses deux côtés.
• Pas de match nul : une fois le plateau rempli, un seul joueur a un tel groupe.

Jouer en premier est un avantage : contre l'ordinateur, vous pouvez choisir les Blancs (menu : Jouez avec).
]]

local YScreen = ScreenBase:extend{}

-- Closing the game drops the AI's search tree (ai.lua, releaseTree).
function YScreen:onCloseWidget()
    if YAI.releaseTree then YAI.releaseTree() end
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function YScreen:init()
    local state = self.plugin:loadState()
    self.board  = YBoard:new()
    if not self.board:load(state) then
        self.board = YBoard:new{ n = self.plugin:getSetting("size", YBoard.DEFAULT_N) }
    end
    ScreenBase.init(self)
    if self:_isAITurn() then
        self:schedule(0.1, function() self:triggerAI() end)
    end
end

function YScreen:isRoundOver()
    return self.board.status ~= "playing"
end

function YScreen:serializeState()
    return self.board:serialize()
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

function YScreen:buildLayout()
    local is_landscape = self:isLandscape()

    local title_bar = self:buildTitleBar(_("Y"), function()
        local items = {
            { text = _("New game"),                callback = function() self:onNewGame() end },
            { text = T(_("Size: %1"), self:_sizeLabel(self.plugin:getSetting("size", YBoard.DEFAULT_N))),
              callback = function() self:openSizeMenu() end },
            { text = self:_diffLabel(),            callback = function() self:openDifficultyMenu() end },
            { text = self:_playersLabel(),         callback = function() self:openPlayersMenu() end },
        }
        -- Only on the human's turn against the AI, right after "New game".
        if self:canSuggest() then
            table.insert(items, 2, { text = _("Suggest a move"), callback = function() self:onSuggest() end })
        end
        if self.plugin:getSetting("players", 1) == 1 then
            items[#items + 1] = { text = self:_playAsLabel(), callback = function() self:openPlayAsMenu() end }
        end
        items[#items + 1] = self:makeRulesButtonConfig(GAME_RULES_EN, GAME_RULES_FR)
        return items
    end)

    local actions = {}
    actions[#actions + 1] = { text = _("Undo"), callback = function() self:onUndo() end }

    local controls_w = self:getControlsWidth()
    self.status_text:setMaxWidth(controls_w)
    local controls = VerticalGroup:new{
        align = "center",
        self.status_text,
        VerticalSpan:new{ width = Size.span.vertical_large },
        self:buildActionBar(actions),
    }

    local budget_w, budget_h = self:getBoardBudget(title_bar, controls)
    local function makeWidget(scale)
        return YBoardWidget:new{
            board        = self.board,
            suggestion   = self.suggestion,
            max_width    = math.floor(budget_w * scale),
            max_height   = math.floor((budget_h - Size.padding.large) * scale),
            onCellAction = function(r, c) self:onCellAction(r, c) end,
        }
    end
    self.board_widget = makeWidget(1)
    -- Size 13 has hexagons under 7 mm wide.
    BoardZoom.attach(self, self.board_widget, {
        cell   = 2 * self.board_widget.hw,
        build  = makeWidget,
        share  = { "suggestion" },
        locate = function(big, r, c)
            local cx, cy = big:center(r, c)
            return cx - big.hw, cy - big.s, 2 * big.hw, 2 * big.s
        end,
    })
    local board_frame = FrameContainer:new{
        padding    = 0,
        margin     = 0,
        bordersize = 0,
        self.board_widget,
    }

    if is_landscape then
        local content = HorizontalGroup:new{
            align = "center",
            board_frame,
            HorizontalSpan:new{ width = self:getGutter() },
            controls,
        }
        self:buildLandscapeLayout(title_bar, content)
    else
        self:buildPortraitLayout(title_bar, board_frame,
            VerticalGroup:new{ align = "center", controls, VerticalSpan:new{ width = self:getGutter() } })
    end
    self:updateStatus()
end

-- ---------------------------------------------------------------------------
-- Turn helpers
-- ---------------------------------------------------------------------------

function YScreen:_isAITurn()
    if self.board.status ~= "playing" then return false end
    if self.plugin:getSetting("players", 1) ~= 1 then return false end
    return self.board.turn ~= self.plugin:getSetting("player_color", YBoard.BLACK)
end

-- ---------------------------------------------------------------------------
-- Moves
-- ---------------------------------------------------------------------------

function YScreen:_afterMove(result)
    self.board_widget:refresh(self)
    self.plugin:saveState(self:serializeState())
    self:updateStatus()
    if result == "won" then
        self:showMessage(self:_winText(), 3)
    elseif self:_isAITurn() then
        self:triggerAI()
    end
end

function YScreen:onCellAction(r, c)
    if self.board.status ~= "playing" or self:_isAITurn() or self.ai_pending then return end
    local result = self.board:play(r, c)
    if result == "occupied" or result == "invalid" or result == "over" then return end
    self:clearSuggestion()
    self:_afterMove(result)
end

-- Against the AI, one tap takes back the AI's reply and your move with it.
function YScreen:onUndo()
    if self.board.status ~= "playing" or self.ai_pending then return end
    if not self.board:undo() then return end
    self:cancelScheduled()  -- a suggestion still being worked out was for the undone position
    self:clearSuggestion()
    if self.plugin:getSetting("players", 1) == 1 then
        while self:_isAITurn() and self.board:undo() do end
    end
    self.board_widget:refresh(self)
    self.plugin:saveState(self:serializeState())
    self:updateStatus()
    -- Undoing the AI's opening leaves it to move again.
    if self:_isAITurn() then self:triggerAI() end
end

-- ---------------------------------------------------------------------------
-- AI
-- ---------------------------------------------------------------------------

function YScreen:triggerAI()
    if not self:_isAITurn() or self.ai_pending then return end
    self.ai_pending = true
    self:updateStatus(_("AI is thinking..."))
    local board = self.board
    self:schedule(0.05, function()
        self.ai_pending = false
        -- A new game may have replaced the board meanwhile.
        if board ~= self.board or not self:_isAITurn() then return end
        local diff = self.plugin:getSetting("difficulty", "medium")
        local result = board:playIndex(YAI.chooseMove(board, diff))
        -- A zoomed board shows the AI's stone, wherever it is.
        self:revealOnZoom(board:lastCell())
        self:_afterMove(result)
    end)
end

-- ---------------------------------------------------------------------------
-- Suggest a move (1-player mode, on the human's turn)
--
-- The engine searches for the human's side at the Hard level, so a
-- suggestion never takes longer than the AI's own Hard move (its CPU-time
-- cap). Deferred like the AI's move; the board widget marks the cell without
-- playing it, and the next move, undo or new game clears it.
-- ---------------------------------------------------------------------------

function YScreen:canSuggest()
    return self.plugin:getSetting("players", 1) == 1
        and self.board.status == "playing"
        and not self:_isAITurn()
        and not self.ai_pending
end

-- Drops the mark and any suggestion still being worked out.
function YScreen:clearSuggestion()
    self._suggest_seq = (self._suggest_seq or 0) + 1
    self.suggestion = nil
    if self.board_widget then self.board_widget.suggestion = nil end
end

function YScreen:onSuggest()
    if not self:canSuggest() then return end
    self:clearSuggestion()
    local seq = self._suggest_seq
    self:updateStatus(_("Thinking…"))
    self:schedule(0.05, function()
        if seq == self._suggest_seq then self:showSuggestion() end
    end)
end

function YScreen:findSuggestion()
    return { cell = YAI.chooseMove(self.board, "hard") }
end

-- Moves a zoomed board's view (common/board_zoom.lua) onto cell i. Cell i
-- is row r's c-th, rows holding 1, 2, ... n cells (board.lua's index);
-- locate places a cell by (r, c).
function YScreen:revealOnZoom(i)
    local zoom = rawget(self, "board_zoom")
    if not (zoom and i) then return end
    local r = 1
    while r * (r + 1) / 2 < i do r = r + 1 end
    zoom:reveal(r, i - r * (r - 1) / 2)
end

function YScreen:showSuggestion()
    local move = self:canSuggest() and self:findSuggestion()
    if move then
        self.suggestion = move
        self.board_widget.suggestion = move
        -- A zoomed board moves its view onto the suggested cell.
        self:revealOnZoom(move.cell)
    end
    self:updateStatus()
end

-- ---------------------------------------------------------------------------
-- New game / settings
-- ---------------------------------------------------------------------------

function YScreen:onNewGame()
    self:cancelScheduled()  -- an AI move still pending belongs to the old game
    self:clearSuggestion()
    self.ai_pending = false
    self.board = YBoard:new{ n = self.plugin:getSetting("size", YBoard.DEFAULT_N) }
    self.plugin:saveState(self:serializeState())
    self:buildLayout()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
    if self:_isAITurn() then
        self:schedule(0.1, function() self:triggerAI() end)
    end
end

function YScreen:openSizeMenu()
    local items = {}
    for _, n in ipairs(YBoard.SIZES) do
        items[#items + 1] = { id = n, text = self:_sizeLabel(n) }
    end
    MenuHelper.openPickerMenu{
        title      = _("Size"),
        items      = items,
        current_id = self.plugin:getSetting("size", YBoard.DEFAULT_N),
        on_select  = function(id)
            self.plugin:saveSetting("size", id)
            self:onNewGame()
        end,
        parent = self,
    }
end

function YScreen:openDifficultyMenu()
    MenuHelper.openDifficultyMenu{
        current   = self.plugin:getSetting("difficulty", "medium"),
        on_select = function(id)
            self.plugin:saveSetting("difficulty", id)
            self:updateStatus()
        end,
        parent = self,
    }
end

function YScreen:openPlayersMenu()
    MenuHelper.openPickerMenu{
        title      = _("Players"),
        items      = {
            { id = 1, text = _("1 player (vs AI)") },
            { id = 2, text = _("2 players") },
        },
        current_id = self.plugin:getSetting("players", 1),
        on_select  = function(id)
            self.plugin:saveSetting("players", id)
            self:onNewGame()
        end,
        parent = self,
    }
end

function YScreen:openPlayAsMenu()
    MenuHelper.openPickerMenu{
        title      = _("Play as"),
        items      = {
            { id = YBoard.BLACK, text = _("Black") },
            { id = YBoard.WHITE, text = _("White") },
        },
        current_id = self.plugin:getSetting("player_color", YBoard.BLACK),
        on_select  = function(id)
            self.plugin:saveSetting("player_color", id)
            self:onNewGame()
        end,
        parent = self,
    }
end

-- ---------------------------------------------------------------------------
-- Status / labels
-- ---------------------------------------------------------------------------

function YScreen:_colorName(p)
    return p == YBoard.BLACK and _("Black") or _("White")
end

function YScreen:_winText()
    return self.board.winner == YBoard.BLACK and _("Black wins!") or _("White wins!")
end

function YScreen:_sizeLabel(n)
    return T(_("%1 rows"), n)
end

function YScreen:_diffLabel()
    local diff = self.plugin:getSetting("difficulty", "medium")
    return T(_("Difficulty: %1"), MenuHelper.DIFFICULTY_LABELS[diff] or diff)
end

function YScreen:_playersLabel()
    return T(_("Players: %1"), self.plugin:getSetting("players", 1))
end

function YScreen:_playAsLabel()
    return T(_("Play as: %1"), self:_colorName(self.plugin:getSetting("player_color", YBoard.BLACK)))
end

function YScreen:updateStatus(msg)
    -- Any move clears the suggestion first, so this lasts until the next one.
    if not msg and self.suggestion then msg = _("Suggested move highlighted") end
    local status
    local board = self.board
    if msg then
        status = msg
    elseif board.status == "won" then
        status = self:_winText()
    else
        local dlabel
        if self.plugin:getSetting("players", 1) == 1 then
            local diff = self.plugin:getSetting("difficulty", "medium")
            dlabel = MenuHelper.DIFFICULTY_LABELS[diff] or diff
        end
        status = self:joinStatus(
            self:_sizeLabel(board.n),
            dlabel,
            T(_("%1 to move"), self:_colorName(board.turn)))
    end
    ScreenBase.updateStatus(self, status)
    self:refreshActionBar()
end

return YScreen
