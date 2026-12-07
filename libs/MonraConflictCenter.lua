-- MonraConflictCenter: one "who does what" window for Monratis' addons (Monra Bag System, Quest Tracker Pro,
-- Who Won That). Every addon ships this same file; the newest copy loaded wins (like LibStub), so the window,
-- its look and the login question are one, whichever of the addons are installed.
--
-- An addon registers a provider:
--   MonraConflictCenter:Register({
--       folder = "MonraBagSystem",          -- addon folder name
--       title = "Monra Bag System",         -- shown name
--       command = "/mbs conflicts",         -- optional, named in the chat line
--       Rows = function() return rows end,  -- rows in effect now, see below
--       Choose = function(id, choice) end,  -- choice "us", "them" or nil (ask again); return true when a /reload is needed
--       MarkAsked = function(id) end,       -- optional: the row was shown to the player
--       NewNotes = function() return { "text", ... } end, -- optional: new automatic notes, not told yet (marked told)
--       Busy = function() return bool end,  -- optional: true holds the login line and question back (a setup guide)
--   })
-- A row: { id, label (feature, localized), us, them (shown names), choice = "us"|"them"|nil, asked = bool,
--          auto = true for our own addons settling it (no choice), note = text, hint = optional extra text }
-- Contract: D:\ai\INTEGRATION_CONTRACT.md, "Conflict handling".
local MINOR = 1

local old = _G.MonraConflictCenter
if type(old) == "table" and (tonumber(old.minor) or 0) >= MINOR then return end

local C = type(old) == "table" and old or {}
_G.MonraConflictCenter = C
C.minor = MINOR
C.providers = type(C.providers) == "table" and C.providers or {}

-- One look for all of them: dark flat panel, thin borders, one gold accent.
local STYLE = {
    bg = { 0.055, 0.055, 0.065, 0.97 },
    panel = { 0.09, 0.09, 0.105, 1 },
    border = { 0.24, 0.24, 0.27, 1 },
    accent = { 0.95, 0.77, 0.30, 1 },
    text = { 0.92, 0.92, 0.92, 1 },
    dim = { 0.62, 0.62, 0.66, 1 },
    good = { 0.45, 0.82, 0.50, 1 },
}
C.STYLE = STYLE

local STRINGS = {
    enUS = {
        title = "Who does what",
        sub = "Our addons share work among themselves. When another addon does the same thing, you choose.",
        ask = "Needs your answer",
        chosen = "Your choices",
        auto = "Settled automatically between our addons",
        none = "Nothing is done twice. No conflicts right now.",
        vs = "%s or %s?",
        reload = "Reload UI",
        reloadNote = "A change needs a UI reload.",
        close = "Close",
        again = "Ask again",
        chat = "%s Type %s to see who does what.",
        chatAsk = "%d question(s) about addons doing the same thing are waiting.",
    },
    deDE = {
        title = "Wer macht was",
        sub = "Unsere Addons teilen die Arbeit unter sich auf. Macht ein anderes Addon dasselbe, entscheidest du.",
        ask = "Braucht deine Antwort",
        chosen = "Deine Wahl",
        auto = "Automatisch zwischen unseren Addons geregelt",
        none = "Nichts wird doppelt gemacht. Derzeit keine Konflikte.",
        vs = "%s oder %s?",
        reload = "UI neu laden",
        reloadNote = "Eine Änderung braucht ein Neuladen der UI.",
        close = "Schließen",
        again = "Erneut fragen",
        chat = "%s Gib %s ein, um zu sehen, wer was macht.",
        chatAsk = "%d Frage(n) zu Addons, die dasselbe tun, warten.",
    },
    frFR = {
        title = "Qui fait quoi",
        sub = "Nos addons se partagent le travail. Quand un autre addon fait la même chose, c'est vous qui choisissez.",
        ask = "Attend votre réponse",
        chosen = "Vos choix",
        auto = "Réglé automatiquement entre nos addons",
        none = "Rien n'est fait deux fois. Aucun conflit pour l'instant.",
        vs = "%s ou %s ?",
        reload = "Recharger l'IU",
        reloadNote = "Un changement nécessite de recharger l'interface.",
        close = "Fermer",
        again = "Redemander",
        chat = "%s Tapez %s pour voir qui fait quoi.",
        chatAsk = "%d question(s) sur des addons qui font la même chose attendent.",
    },
    esES = {
        title = "Quién hace qué",
        sub = "Nuestros addons se reparten el trabajo. Si otro addon hace lo mismo, eliges tú.",
        ask = "Necesita tu respuesta",
        chosen = "Tus elecciones",
        auto = "Resuelto automáticamente entre nuestros addons",
        none = "Nada se hace dos veces. Ahora no hay conflictos.",
        vs = "¿%s o %s?",
        reload = "Recargar IU",
        reloadNote = "Un cambio necesita recargar la interfaz.",
        close = "Cerrar",
        again = "Preguntar otra vez",
        chat = "%s Escribe %s para ver quién hace qué.",
        chatAsk = "%d pregunta(s) sobre addons que hacen lo mismo esperan.",
    },
    itIT = {
        title = "Chi fa cosa",
        sub = "I nostri addon si dividono il lavoro. Se un altro addon fa la stessa cosa, scegli tu.",
        ask = "Serve la tua risposta",
        chosen = "Le tue scelte",
        auto = "Risolto automaticamente tra i nostri addon",
        none = "Niente viene fatto due volte. Nessun conflitto ora.",
        vs = "%s o %s?",
        reload = "Ricarica IU",
        reloadNote = "Una modifica richiede di ricaricare l'interfaccia.",
        close = "Chiudi",
        again = "Chiedi di nuovo",
        chat = "%s Scrivi %s per vedere chi fa cosa.",
        chatAsk = "%d domanda/e su addon che fanno la stessa cosa in attesa.",
    },
    ptBR = {
        title = "Quem faz o quê",
        sub = "Nossos addons dividem o trabalho entre si. Quando outro addon faz a mesma coisa, você escolhe.",
        ask = "Precisa da sua resposta",
        chosen = "Suas escolhas",
        auto = "Resolvido automaticamente entre nossos addons",
        none = "Nada é feito duas vezes. Nenhum conflito agora.",
        vs = "%s ou %s?",
        reload = "Recarregar IU",
        reloadNote = "Uma mudança precisa recarregar a interface.",
        close = "Fechar",
        again = "Perguntar de novo",
        chat = "%s Digite %s para ver quem faz o quê.",
        chatAsk = "%d pergunta(s) sobre addons que fazem a mesma coisa aguardando.",
    },
    ruRU = {
        title = "Кто что делает",
        sub = "Наши аддоны делят работу между собой. Если другой аддон делает то же самое, выбираете вы.",
        ask = "Нужен ваш ответ",
        chosen = "Ваш выбор",
        auto = "Решено автоматически между нашими аддонами",
        none = "Ничего не делается дважды. Конфликтов нет.",
        vs = "%s или %s?",
        reload = "Перезагрузить UI",
        reloadNote = "Изменение требует перезагрузки интерфейса.",
        close = "Закрыть",
        again = "Спросить снова",
        chat = "%s Введите %s, чтобы увидеть, кто что делает.",
        chatAsk = "Ждут вопросов об аддонах, делающих одно и то же: %d.",
    },
    koKR = {
        title = "누가 무엇을 하나",
        sub = "우리 애드온끼리는 작업을 나눕니다. 다른 애드온이 같은 일을 하면 직접 선택하세요.",
        ask = "답변 필요",
        chosen = "선택한 항목",
        auto = "우리 애드온끼리 자동으로 정리됨",
        none = "중복 작업이 없습니다. 현재 충돌 없음.",
        vs = "%s 또는 %s?",
        reload = "UI 재시작",
        reloadNote = "변경 사항을 적용하려면 UI를 재시작해야 합니다.",
        close = "닫기",
        again = "다시 묻기",
        chat = "%s 누가 무엇을 하는지 보려면 %s 입력.",
        chatAsk = "같은 일을 하는 애드온에 대한 질문 %d개가 대기 중입니다.",
    },
    zhCN = {
        title = "谁来做什么",
        sub = "我们的插件之间会自行分工。若其他插件做同样的事，由你选择。",
        ask = "需要你的回答",
        chosen = "你的选择",
        auto = "我们的插件之间已自动处理",
        none = "没有重复的功能。目前没有冲突。",
        vs = "%s 还是 %s？",
        reload = "重载界面",
        reloadNote = "有更改需要重载界面。",
        close = "关闭",
        again = "重新询问",
        chat = "%s 输入 %s 查看谁来做什么。",
        chatAsk = "有 %d 个关于插件功能重复的问题等待回答。",
    },
    zhTW = {
        title = "誰來做什麼",
        sub = "我們的插件之間會自行分工。若其他插件做同樣的事，由你選擇。",
        ask = "需要你的回答",
        chosen = "你的選擇",
        auto = "我們的插件之間已自動處理",
        none = "沒有重複的功能。目前沒有衝突。",
        vs = "%s 還是 %s？",
        reload = "重新載入介面",
        reloadNote = "有變更需要重新載入介面。",
        close = "關閉",
        again = "重新詢問",
        chat = "%s 輸入 %s 查看誰來做什麼。",
        chatAsk = "有 %d 個關於插件功能重複的問題等待回答。",
    },
    plPL = {
        title = "Kto co robi",
        sub = "Nasze addony dzielą się pracą między sobą. Gdy inny addon robi to samo, wybierasz ty.",
        ask = "Czeka na twoją odpowiedź",
        chosen = "Twoje wybory",
        auto = "Ustalone automatycznie między naszymi addonami",
        none = "Nic nie jest robione dwa razy. Brak konfliktów.",
        vs = "%s czy %s?",
        reload = "Przeładuj UI",
        reloadNote = "Zmiana wymaga przeładowania UI.",
        close = "Zamknij",
        again = "Zapytaj ponownie",
        chat = "%s Wpisz %s, aby zobaczyć, kto co robi.",
        chatAsk = "Czeka pytań o addony robiące to samo: %d.",
    },
}
STRINGS.esMX = STRINGS.esES

local function T(key)
    local loc = type(GetLocale) == "function" and GetLocale() or "enUS"
    local s = STRINGS[loc] or STRINGS.enUS
    return s[key] or STRINGS.enUS[key]
end
C.T = T

local function Hex(c)
    local function byte(v) return math.floor(v * 255 + 0.5) end
    return string.format("ff%02x%02x%02x", byte(c[1]), byte(c[2]), byte(c[3]))
end

---------------------------------------------------------------------------
-- Providers
---------------------------------------------------------------------------

function C:Register(provider)
    if type(provider) ~= "table" or type(provider.folder) ~= "string" or type(provider.Rows) ~= "function" then
        return
    end
    for i, p in ipairs(self.providers) do
        if p.folder == provider.folder then
            self.providers[i] = provider
            return
        end
    end
    self.providers[#self.providers + 1] = provider
    table.sort(self.providers, function(a, b) return a.folder < b.folder end)
end

local function SafeRows(p)
    local ok, rows = pcall(p.Rows)
    if not ok or type(rows) ~= "table" then return {} end
    local out = {}
    for _, r in ipairs(rows) do
        if type(r) == "table" and r.id ~= nil then out[#out + 1] = r end
    end
    return out
end

-- Every row of every addon, split in three lists: { provider, row } pairs.
function C:Collect()
    local ask, chosen, auto = {}, {}, {}
    for _, p in ipairs(self.providers) do
        for _, r in ipairs(SafeRows(p)) do
            local item = { provider = p, row = r }
            if r.auto then
                auto[#auto + 1] = item
            elseif r.choice == "us" or r.choice == "them" then
                chosen[#chosen + 1] = item
            else
                ask[#ask + 1] = item
            end
        end
    end
    return ask, chosen, auto
end

function C:Choose(provider, id, choice)
    if type(provider.Choose) ~= "function" then return end
    local ok, reload = pcall(provider.Choose, id, choice)
    if ok and reload then self.needReload = true end
    if self.frame and self.frame:IsShown() then self:Refresh() end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function Fill(region, c)
    region:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
end

local function Border(frame, c)
    if frame.cfcEdges then
        for _, e in ipairs(frame.cfcEdges) do Fill(e, c) end
        return
    end
    local edges = {}
    for i = 1, 4 do
        local t = frame:CreateTexture(nil, "BORDER")
        Fill(t, c)
        edges[i] = t
    end
    edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(1)
    edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(1)
    edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(1)
    edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(1)
    frame.cfcEdges = edges
end

local function Text(parent, font, color, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    if size then
        local path, _, flags = fs:GetFont()
        if path then fs:SetFont(path, size, flags) end
    end
    local c = color or STYLE.text
    fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
    fs:SetJustifyH("LEFT")
    return fs
end

-- A flat button; `selected` fills it with the accent.
local function FlatButton(parent, label, width)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 110, 22)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.label = Text(b, "GameFontHighlightSmall")
    b.label:SetPoint("CENTER")
    b.label:SetJustifyH("CENTER")
    b.label:SetText(label)
    function b:SetSelected(on)
        self.selected = on and true or false
        if on then
            Fill(self.bg, { STYLE.accent[1], STYLE.accent[2], STYLE.accent[3], 0.28 })
            Border(self, STYLE.accent)
            self.label:SetTextColor(1, 1, 1, 1)
        else
            Fill(self.bg, STYLE.panel)
            Border(self, STYLE.border)
            self.label:SetTextColor(STYLE.dim[1], STYLE.dim[2], STYLE.dim[3], 1)
        end
    end
    b:SetScript("OnEnter", function(self)
        if not self.selected then Border(self, { STYLE.accent[1], STYLE.accent[2], STYLE.accent[3], 0.7 }) end
    end)
    b:SetScript("OnLeave", function(self) self:SetSelected(self.selected) end)
    b:SetSelected(false)
    return b
end
C.FlatButton = FlatButton

local WIDTH, PAD = 560, 16

function C:Create()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "MonraConflictCenterFrame", UIParent)
    f:SetSize(WIDTH, 460)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    Fill(f.bg, STYLE.bg)
    Border(f, STYLE.border)
    f.stripe = f:CreateTexture(nil, "ARTWORK")
    f.stripe:SetPoint("TOPLEFT", 1, -1)
    f.stripe:SetPoint("TOPRIGHT", -1, -1)
    f.stripe:SetHeight(2)
    Fill(f.stripe, STYLE.accent)

    f.title = Text(f, "GameFontNormalLarge", STYLE.accent)
    f.title:SetPoint("TOPLEFT", PAD, -PAD)
    f.title:SetText(T("title"))
    f.sub = Text(f, "GameFontHighlightSmall", STYLE.dim)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -6)
    f.sub:SetWidth(WIDTH - 2 * PAD)
    f.sub:SetText(T("sub"))

    f.closeX = CreateFrame("Button", nil, f)
    f.closeX:SetSize(20, 20)
    f.closeX:SetPoint("TOPRIGHT", -8, -8)
    f.closeX.label = Text(f.closeX, "GameFontNormal", STYLE.dim)
    f.closeX.label:SetPoint("CENTER")
    f.closeX.label:SetText("x")
    f.closeX:SetScript("OnClick", function() f:Hide() end)
    f.closeX:SetScript("OnEnter", function(b) b.label:SetTextColor(1, 1, 1, 1) end)
    f.closeX:SetScript("OnLeave", function(b) b.label:SetTextColor(STYLE.dim[1], STYLE.dim[2], STYLE.dim[3], 1) end)

    f.scroll = CreateFrame("ScrollFrame", nil, f)
    f.scroll:SetPoint("TOPLEFT", PAD, -70)
    f.scroll:SetPoint("BOTTOMRIGHT", -PAD, 50)
    f.body = CreateFrame("Frame", nil, f.scroll)
    f.body:SetSize(WIDTH - 2 * PAD, 10)
    f.scroll:SetScrollChild(f.body)
    f.scroll:EnableMouseWheel(true)
    f.scroll:SetScript("OnMouseWheel", function(s, delta)
        local max = math.max(0, f.body:GetHeight() - s:GetHeight())
        s:SetVerticalScroll(math.min(max, math.max(0, s:GetVerticalScroll() - delta * 40)))
    end)

    f.reloadNote = Text(f, "GameFontHighlightSmall", STYLE.accent)
    f.reloadNote:SetPoint("BOTTOMLEFT", PAD, 20)
    f.reloadNote:SetText(T("reloadNote"))
    f.reload = FlatButton(f, T("reload"), 120)
    f.reload:SetPoint("BOTTOMRIGHT", -PAD - 110 - 8, 14)
    f.reload:SetSelected(true)
    f.reload:SetScript("OnClick", function() if ReloadUI then ReloadUI() end end)
    f.close = FlatButton(f, T("close"), 110)
    f.close:SetPoint("BOTTOMRIGHT", -PAD, 14)
    f.close:SetScript("OnClick", function() f:Hide() end)

    f.pool = {}
    if UISpecialFrames then tinsert(UISpecialFrames, "MonraConflictCenterFrame") end
    f:Hide()
    self.frame = f
    return f
end

local function Header(f, i, y, text)
    local h = f.pool["h" .. i]
    if not h then
        h = CreateFrame("Frame", nil, f.body)
        h:SetHeight(22)
        h.text = Text(h, "GameFontNormal", STYLE.accent)
        h.text:SetPoint("LEFT", 0, 0)
        h.line = h:CreateTexture(nil, "ARTWORK")
        h.line:SetPoint("BOTTOMLEFT")
        h.line:SetPoint("BOTTOMRIGHT")
        h.line:SetHeight(1)
        Fill(h.line, STYLE.border)
        f.pool["h" .. i] = h
    end
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", 0, -y)
    h:SetPoint("TOPRIGHT", 0, -y)
    h.text:SetText(text)
    h:Show()
    return y + 28
end

local function Row(center, f, i, y, item)
    local key = "r" .. i
    local r = f.pool[key]
    if not r then
        r = CreateFrame("Frame", nil, f.body)
        r.bg = r:CreateTexture(nil, "BACKGROUND")
        r.bg:SetAllPoints()
        Fill(r.bg, STYLE.panel)
        Border(r, STYLE.border)
        r.addon = Text(r, "GameFontDisableSmall", STYLE.dim)
        r.addon:SetPoint("TOPRIGHT", -8, -7)
        r.addon:SetJustifyH("RIGHT")
        r.label = Text(r, "GameFontHighlight")
        r.label:SetPoint("TOPLEFT", 8, -7)
        r.label:SetPoint("RIGHT", r.addon, "LEFT", -8, 0)
        r.note = Text(r, "GameFontHighlightSmall", STYLE.dim)
        r.note:SetPoint("TOPLEFT", r.label, "BOTTOMLEFT", 0, -4)
        r.note:SetWidth(WIDTH - 2 * PAD - 16)
        r.us = FlatButton(r, "", 150)
        r.them = FlatButton(r, "", 150)
        r.again = FlatButton(r, T("again"), 110)
        f.pool[key] = r
    end
    local row, p = item.row, item.provider
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -y)
    r:SetPoint("TOPRIGHT", 0, -y)
    r.addon:SetText(p.title or p.folder)
    r.label:SetText(tostring(row.label or row.feature or row.id))
    local note = row.note
    if not row.auto and (row.us and row.them) and row.choice == nil then
        note = string.format(T("vs"), tostring(row.us), tostring(row.them)) .. (note and ("  " .. note) or "")
    end
    if row.hint then note = (note and (note .. "\n") or "") .. "|c" .. Hex(STYLE.accent) .. row.hint .. "|r" end
    r.note:SetText(note or "")
    local h = 14 + r.label:GetStringHeight() + 4 + (note and r.note:GetStringHeight() or 0)
    if row.auto then
        r.label:SetTextColor(STYLE.good[1], STYLE.good[2], STYLE.good[3], 1)
        r.us:Hide(); r.them:Hide(); r.again:Hide()
    else
        r.label:SetTextColor(STYLE.text[1], STYLE.text[2], STYLE.text[3], 1)
        r.us.label:SetText(tostring(row.us or "?"))
        r.them.label:SetText(tostring(row.them or "?"))
        r.us:ClearAllPoints(); r.them:ClearAllPoints(); r.again:ClearAllPoints()
        r.us:SetPoint("TOPLEFT", 8, -h)
        r.them:SetPoint("LEFT", r.us, "RIGHT", 8, 0)
        r.again:SetPoint("LEFT", r.them, "RIGHT", 8, 0)
        r.us:SetSelected(row.choice == "us")
        r.them:SetSelected(row.choice == "them")
        r.us:SetScript("OnClick", function() center:Choose(p, row.id, "us") end)
        r.them:SetScript("OnClick", function() center:Choose(p, row.id, "them") end)
        r.again:SetScript("OnClick", function() center:Choose(p, row.id, nil) end)
        r.us:Show(); r.them:Show()
        if row.choice then r.again:Show() else r.again:Hide() end
        h = h + 22 + 8
    end
    r:SetHeight(h)
    r:Show()
    if not row.auto and type(p.MarkAsked) == "function" and not row.asked then pcall(p.MarkAsked, row.id) end
    return y + h + 6
end

function C:Refresh()
    local f = self:Create()
    for _, w in pairs(f.pool) do w:Hide() end
    local ask, chosen, auto = self:Collect()
    local y, hi, ri = 0, 0, 0
    local function section(title, list)
        if #list == 0 then return end
        hi = hi + 1
        y = Header(f, hi, y, title)
        for _, item in ipairs(list) do
            ri = ri + 1
            y = Row(self, f, ri, y, item)
        end
        y = y + 6
    end
    section(T("ask"), ask)
    section(T("chosen"), chosen)
    section(T("auto"), auto)
    if not f.empty then
        f.empty = Text(f.body, "GameFontHighlight", STYLE.dim)
        f.empty:SetPoint("TOPLEFT", 0, -8)
        f.empty:SetText(T("none"))
    end
    f.empty:SetShown(y == 0)
    f.body:SetHeight(math.max(y, 20))
    f.scroll:SetVerticalScroll(0)
    f.reload:SetShown(self.needReload and true or false)
    f.reloadNote:SetShown(self.needReload and true or false)
    return #ask, #chosen, #auto
end

function C:Open()
    if not CreateFrame then return end
    self:Refresh()
    self.frame:Show()
end

function C:Toggle()
    if self.frame and self.frame:IsShown() then self.frame:Hide() else self:Open() end
end

---------------------------------------------------------------------------
-- Login: one chat line for all addons, and the window when a new question waits
---------------------------------------------------------------------------

function C:Command()
    for _, p in ipairs(self.providers) do
        if type(p.command) == "string" then return p.command end
    end
    return "/mbs conflicts"
end

function C:Announce()
    local notes = {}
    for _, p in ipairs(self.providers) do
        if type(p.NewNotes) == "function" then
            local ok, list = pcall(p.NewNotes)
            if ok and type(list) == "table" then
                for _, n in ipairs(list) do notes[#notes + 1] = tostring(n) end
            end
        end
    end
    local ask = self:Collect()
    local unasked = 0
    for _, item in ipairs(ask) do
        if not item.row.asked then unasked = unasked + 1 end
    end
    if #notes > 0 and DEFAULT_CHAT_FRAME then
        local text = table.concat(notes, " ")
        if #ask > 0 then text = text .. " " .. string.format(T("chatAsk"), #ask) end
        DEFAULT_CHAT_FRAME:AddMessage("|c" .. Hex(STYLE.accent) .. T("title") .. ":|r "
            .. string.format(T("chat"), text, self:Command()))
    end
    return unasked
end

-- True while a provider wants the login line and question held back.
function C:Busy()
    for _, p in ipairs(self.providers) do
        if type(p.Busy) == "function" then
            local ok, busy = pcall(p.Busy)
            if ok and busy then return true end
        end
    end
    return false
end

function C:OnLogin()
    if self.loginDone then return end
    self.loginDone = true
    local function run()
        if InCombatLockdown and InCombatLockdown() then
            self.waitCombat = true
            return
        end
        if self:Busy() then
            if C_Timer and C_Timer.After then C_Timer.After(5, run) end
            return
        end
        local unasked = self:Announce()
        if unasked > 0 then self:Open() end
    end
    if C_Timer and C_Timer.After then C_Timer.After(6, run) else run() end
end

if not C.events and CreateFrame then
    C.events = CreateFrame("Frame")
    C.events:RegisterEvent("PLAYER_LOGIN")
    C.events:RegisterEvent("PLAYER_REGEN_ENABLED")
    -- Looks the center up again on every event: a newer copy loaded later takes over these calls.
    C.events:SetScript("OnEvent", function(_, event)
        local center = _G.MonraConflictCenter
        if type(center) ~= "table" then return end
        if event == "PLAYER_LOGIN" then
            center:OnLogin()
        elseif center.waitCombat then
            center.waitCombat = false
            local unasked = center:Announce()
            if unasked > 0 then center:Open() end
        end
    end)
end
