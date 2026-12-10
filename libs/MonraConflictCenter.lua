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
--          auto = true for our own addons settling it (no choice), note = text, hint = optional extra text,
--          feature = stable feature id, owner / off = shown names of the addon doing it / stepping aside (auto rows),
--          offFolder = their whole addon, turned off for this character when "us" is picked, ourFolder = the same
--          for "them" (the center does it, offers the reload and undoes it when the answer changes),
--          usName / themName = longer names for the notes when the buttons carry short ones }
-- A provider may also lend a saved table: Store = function() return db.centerStore end (the center's own
-- questions remember there which were shown).
-- The center asks on its own about an EllesmereUI module and a whole addon made for the same job (MODULE_PAIRS).
-- Automatic rows of several addons about the same feature and owner are shown as one line.
-- Contract: D:\ai\INTEGRATION_CONTRACT.md, "Conflict handling".
local MINOR = 4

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
    panelHi = { 0.12, 0.12, 0.14, 1 },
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
        sub = "When two addons do the same job, pick which one does it.",
        ask = "Needs your answer",
        chosen = "Your choices",
        auto = "Settled automatically",
        allTo = "%s for all",
        none = "Nothing is done twice. No conflicts right now.",
        insteadOf = "instead of %s",
        reload = "Reload UI",
        reloadNote = "A change needs a UI reload.",
        close = "Close",
        again = "Ask again",
        chat = "%s Type %s to see who does what.",
        chatAsk = "%d question(s) about addons doing the same thing are waiting.",
        bothRun = "Both run now.",
        turnsOff = "The one you do not pick is turned off for this character (after a UI reload).",
        pickOff = "Picking %s turns %s off for this character (after a UI reload).",
        offAfterReload = "%s is off for this character after a UI reload.",
        stillOn = "%s still runs: pick %s again to turn it off.",
        f_nameplates = "Nameplates",
        f_meters = "Damage meter",
        f_unitframes = "Unit frames",
        f_raidframes = "Party and raid frames",
        f_actionbars = "Action bars",
        f_chat = "Chat window",
        f_minimap = "Minimap",
        f_tracker = "Quest tracker",
        f_bags = "Bag window",
        f_groupfinder = "Group finder",
    },
    deDE = {
        title = "Wer macht was",
        sub = "Machen zwei Addons dieselbe Aufgabe, wähle, welches sie übernimmt.",
        ask = "Braucht deine Antwort",
        chosen = "Deine Wahl",
        auto = "Automatisch geregelt",
        allTo = "%s für alles",
        none = "Nichts wird doppelt gemacht. Derzeit keine Konflikte.",
        insteadOf = "statt %s",
        reload = "UI neu laden",
        reloadNote = "Eine Änderung braucht ein Neuladen der UI.",
        close = "Schließen",
        again = "Erneut fragen",
        chat = "%s Gib %s ein, um zu sehen, wer was macht.",
        chatAsk = "%d Frage(n) zu Addons, die dasselbe tun, warten.",
        bothRun = "Beide laufen gerade.",
        turnsOff = "Das nicht gewählte wird für diesen Charakter ausgeschaltet (nach einem Neuladen der UI).",
        pickOff = "Mit %s wird %s für diesen Charakter ausgeschaltet (nach einem Neuladen der UI).",
        offAfterReload = "%s ist nach einem Neuladen der UI für diesen Charakter aus.",
        stillOn = "%s läuft noch: wähle erneut %s, um es auszuschalten.",
        f_nameplates = "Namensplaketten",
        f_meters = "Schadensmesser",
        f_unitframes = "Einheitenfenster",
        f_raidframes = "Gruppen- und Schlachtzugsfenster",
        f_actionbars = "Aktionsleisten",
        f_chat = "Chatfenster",
        f_minimap = "Minikarte",
        f_tracker = "Questtracker",
        f_bags = "Taschenfenster",
        f_groupfinder = "Gruppensuche",
    },
    frFR = {
        title = "Qui fait quoi",
        sub = "Quand deux addons font le même travail, choisissez lequel le fait.",
        ask = "Attend votre réponse",
        chosen = "Vos choix",
        auto = "Réglé automatiquement",
        allTo = "%s pour tout",
        none = "Rien n'est fait deux fois. Aucun conflit pour l'instant.",
        insteadOf = "au lieu de %s",
        reload = "Recharger l'IU",
        reloadNote = "Un changement nécessite de recharger l'interface.",
        close = "Fermer",
        again = "Redemander",
        chat = "%s Tapez %s pour voir qui fait quoi.",
        chatAsk = "%d question(s) sur des addons qui font la même chose attendent.",
    },
    esES = {
        title = "Quién hace qué",
        sub = "Cuando dos addons hacen la misma tarea, elige cuál la hace.",
        ask = "Necesita tu respuesta",
        chosen = "Tus elecciones",
        auto = "Resuelto automáticamente",
        allTo = "%s para todo",
        none = "Nada se hace dos veces. Ahora no hay conflictos.",
        insteadOf = "en lugar de %s",
        reload = "Recargar IU",
        reloadNote = "Un cambio necesita recargar la interfaz.",
        close = "Cerrar",
        again = "Preguntar otra vez",
        chat = "%s Escribe %s para ver quién hace qué.",
        chatAsk = "%d pregunta(s) sobre addons que hacen lo mismo esperan.",
    },
    itIT = {
        title = "Chi fa cosa",
        sub = "Quando due addon fanno lo stesso lavoro, scegli quale lo fa.",
        ask = "Serve la tua risposta",
        chosen = "Le tue scelte",
        auto = "Risolto automaticamente",
        allTo = "%s per tutto",
        none = "Niente viene fatto due volte. Nessun conflitto ora.",
        insteadOf = "invece di %s",
        reload = "Ricarica IU",
        reloadNote = "Una modifica richiede di ricaricare l'interfaccia.",
        close = "Chiudi",
        again = "Chiedi di nuovo",
        chat = "%s Scrivi %s per vedere chi fa cosa.",
        chatAsk = "%d domanda/e su addon che fanno la stessa cosa in attesa.",
    },
    ptBR = {
        title = "Quem faz o quê",
        sub = "Quando dois addons fazem o mesmo trabalho, escolha qual deles faz.",
        ask = "Precisa da sua resposta",
        chosen = "Suas escolhas",
        auto = "Resolvido automaticamente",
        allTo = "%s para tudo",
        none = "Nada é feito duas vezes. Nenhum conflito agora.",
        insteadOf = "em vez de %s",
        reload = "Recarregar IU",
        reloadNote = "Uma mudança precisa recarregar a interface.",
        close = "Fechar",
        again = "Perguntar de novo",
        chat = "%s Digite %s para ver quem faz o quê.",
        chatAsk = "%d pergunta(s) sobre addons que fazem a mesma coisa aguardando.",
    },
    ruRU = {
        title = "Кто что делает",
        sub = "Если два аддона делают одно и то же, выберите, какой из них будет это делать.",
        ask = "Нужен ваш ответ",
        chosen = "Ваш выбор",
        auto = "Решено автоматически",
        allTo = "%s для всего",
        none = "Ничего не делается дважды. Конфликтов нет.",
        insteadOf = "вместо %s",
        reload = "Перезагрузить UI",
        reloadNote = "Изменение требует перезагрузки интерфейса.",
        close = "Закрыть",
        again = "Спросить снова",
        chat = "%s Введите %s, чтобы увидеть, кто что делает.",
        chatAsk = "Ждут вопросов об аддонах, делающих одно и то же: %d.",
    },
    koKR = {
        title = "누가 무엇을 하나",
        sub = "두 애드온이 같은 일을 하면 어느 쪽이 할지 고르세요.",
        ask = "답변 필요",
        chosen = "선택한 항목",
        auto = "자동으로 정리됨",
        allTo = "모두 %s",
        none = "중복 작업이 없습니다. 현재 충돌 없음.",
        insteadOf = "%s 대신",
        reload = "UI 재시작",
        reloadNote = "변경 사항을 적용하려면 UI를 재시작해야 합니다.",
        close = "닫기",
        again = "다시 묻기",
        chat = "%s 누가 무엇을 하는지 보려면 %s 입력.",
        chatAsk = "같은 일을 하는 애드온에 대한 질문 %d개가 대기 중입니다.",
    },
    zhCN = {
        title = "谁来做什么",
        sub = "两个插件做同样的事时，选择由哪一个来做。",
        ask = "需要你的回答",
        chosen = "你的选择",
        auto = "已自动处理",
        allTo = "全部用 %s",
        none = "没有重复的功能。目前没有冲突。",
        insteadOf = "代替 %s",
        reload = "重载界面",
        reloadNote = "有更改需要重载界面。",
        close = "关闭",
        again = "重新询问",
        chat = "%s 输入 %s 查看谁来做什么。",
        chatAsk = "有 %d 个关于插件功能重复的问题等待回答。",
    },
    zhTW = {
        title = "誰來做什麼",
        sub = "兩個插件做同樣的事時，選擇由哪一個來做。",
        ask = "需要你的回答",
        chosen = "你的選擇",
        auto = "已自動處理",
        allTo = "全部用 %s",
        none = "沒有重複的功能。目前沒有衝突。",
        insteadOf = "取代 %s",
        reload = "重新載入介面",
        reloadNote = "有變更需要重新載入介面。",
        close = "關閉",
        again = "重新詢問",
        chat = "%s 輸入 %s 查看誰來做什麼。",
        chatAsk = "有 %d 個關於插件功能重複的問題等待回答。",
    },
    plPL = {
        title = "Kto co robi",
        sub = "Gdy dwa addony robią to samo, wybierz, który ma to robić.",
        ask = "Czeka na twoją odpowiedź",
        chosen = "Twoje wybory",
        auto = "Ustalone automatycznie",
        allTo = "%s do wszystkiego",
        none = "Nic nie jest robione dwa razy. Brak konfliktów.",
        insteadOf = "zamiast %s",
        reload = "Przeładuj UI",
        reloadNote = "Zmiana wymaga przeładowania UI.",
        close = "Zamknij",
        again = "Zapytaj ponownie",
        chat = "%s Wpisz %s, aby zobaczyć, kto co robi.",
        chatAsk = "Czeka pytań o addony robiące to samo: %d.",
        bothRun = "Teraz działają oba.",
        turnsOff = "Ten, którego nie wybierzesz, zostanie wyłączony dla tej postaci (po przeładowaniu UI).",
        pickOff = "Wybór %s wyłącza %s dla tej postaci (po przeładowaniu UI).",
        offAfterReload = "%s będzie wyłączony dla tej postaci po przeładowaniu UI.",
        stillOn = "%s nadal działa: wybierz ponownie %s, aby go wyłączyć.",
        f_nameplates = "Paski nad postaciami (nameplates)",
        f_meters = "Licznik obrażeń",
        f_unitframes = "Ramki jednostek",
        f_raidframes = "Ramki drużyny i rajdu",
        f_actionbars = "Paski akcji",
        f_chat = "Okno czatu",
        f_minimap = "Minimapa",
        f_tracker = "Tracker questów",
        f_bags = "Okno torby",
        f_groupfinder = "Wyszukiwarka grup",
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

-- The shown name of an addon folder, when one of our providers is that addon.
function C:TitleOf(folder)
    for _, p in ipairs(self.providers) do
        if p.folder == folder then return p.title or folder end
    end
    return folder
end

-- Feature, owner and the addon stepping aside of an automatic row. Older providers do not send them, so they are
-- read from the row's parts: an id "feature>offFolder" (the owner's row), or us = the provider stepping aside and
-- them = the owner.
local function AutoParts(center, p, r)
    local id = tostring(r.id)
    local feature = r.feature or id:match("^([^>]+)") or id
    local offFolder = id:match(">(.+)$")
    local owner = r.owner or (offFolder and (p.title or p.folder)) or r.them or (p.title or p.folder)
    local off = r.off or (offFolder and center:TitleOf(offFolder)) or r.us or (p.title or p.folder)
    return tostring(feature), tostring(owner), tostring(off)
end

-- Every row of every addon, split in three lists of { provider, row, key } items. Automatic rows about the same
-- feature and owner are one item: `offs` lists every addon that steps aside, the owner's own row gives the label.
function C:Collect()
    local ask, chosen, auto = {}, {}, {}
    local merged = {}
    for _, p in ipairs(self.providers) do
        for _, r in ipairs(SafeRows(p)) do
            if r.auto then
                local feature, owner, off = AutoParts(self, p, r)
                local key = "auto:" .. feature .. ">" .. owner
                local item = merged[key]
                if not item then
                    item = { provider = p, row = r, key = key, owner = owner, offs = {}, auto = true }
                    merged[key] = item
                    auto[#auto + 1] = item
                elseif (p.title or p.folder) == owner then
                    item.provider, item.row = p, r
                end
                local known = false
                for _, o in ipairs(item.offs) do known = known or o == off end
                if not known and off ~= owner then item.offs[#item.offs + 1] = off end
            else
                local item = { provider = p, row = r, key = p.folder .. ":" .. tostring(r.id) }
                if r.choice == "us" or r.choice == "them" then
                    chosen[#chosen + 1] = item
                else
                    ask[#ask + 1] = item
                end
            end
        end
    end
    return ask, chosen, auto
end

---------------------------------------------------------------------------
-- Whole addons and modules: turned off (or back on) in the addon list for this character, the way the game's
-- AddOns list and EllesmereUI's own module switch do it. It takes effect after a UI reload.
---------------------------------------------------------------------------

C.pendingOff = type(C.pendingOff) == "table" and C.pendingOff or {}

local function AddonLoaded(folder)
    local CA = C_AddOns
    local fn = (CA and CA.IsAddOnLoaded) or IsAddOnLoaded
    if not fn then return false end
    local ok, loaded = pcall(fn, folder)
    return ok and loaded and true or false
end
C.AddonLoaded = AddonLoaded

-- An addon's shown name: its title without color codes, else its folder.
local function AddonTitle(folder)
    local CA = C_AddOns
    local fn = (CA and CA.GetAddOnMetadata) or GetAddOnMetadata
    local ok, title = false, nil
    if fn then ok, title = pcall(fn, folder, "Title") end
    if not ok or type(title) ~= "string" or title == "" then return folder end
    title = title:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return title ~= "" and title or folder
end

function C:SetAddonOn(folder, on)
    local CA = C_AddOns
    local fn = on and ((CA and CA.EnableAddOn) or EnableAddOn) or ((CA and CA.DisableAddOn) or DisableAddOn)
    if not fn then return false end
    -- this character: the game's own AddOns list names it by GUID (a name does nothing there)
    local who = (UnitGUID and UnitGUID("player")) or (UnitName and UnitName("player")) or nil
    if not pcall(fn, folder, who) then return false end
    if CA and CA.SaveAddOns then pcall(CA.SaveAddOns) end
    -- EllesmereUI's own switch marks its bags as the player's pick, so its start-up check leaves them alone
    if folder == "EllesmereUIBags" and type(_G.EllesmereUIDB) == "table" then _G.EllesmereUIDB.bagsUserChosen = true end
    if on then self.pendingOff[folder] = nil else self.pendingOff[folder] = true end
    self.needReload = true
    return true
end

-- A row may name the addon that stops when a side is picked: offFolder (theirs, when "us" is picked) and
-- ourFolder (when "them" is picked). An earlier pick of this session is undone when the answer changes.
local function ApplyFolders(center, row, choice)
    if type(row) ~= "table" then return end
    local keep = { [tostring(row.offFolder)] = choice == "us", [tostring(row.ourFolder)] = choice == "them" }
    for _, folder in ipairs({ row.offFolder, row.ourFolder }) do
        if folder and center.pendingOff[folder] and not keep[folder] then center:SetAddonOn(folder, true) end
    end
    if choice == "us" and row.offFolder and not center.pendingOff[row.offFolder] then
        center:SetAddonOn(row.offFolder, false)
    elseif choice == "them" and row.ourFolder and not center.pendingOff[row.ourFolder] then
        center:SetAddonOn(row.ourFolder, false)
    end
end

local function CallChoose(center, provider, id, choice, row)
    if type(provider.Choose) == "function" then
        local ok, reload = pcall(provider.Choose, id, choice)
        if ok and reload then center.needReload = true end
    end
    ApplyFolders(center, row, choice)
end

function C:Choose(provider, id, choice, row)
    CallChoose(self, provider, id, choice, row)
    if self.frame and self.frame:IsShown() then self:Refresh(true) end
end

-- One addon's section: that addon does every one of its jobs (the button in its caption).
function C:ChooseAllFor(provider)
    local ask, chosen = self:Collect()
    for _, list in ipairs({ ask, chosen }) do
        for _, item in ipairs(list) do
            if item.provider == provider and item.row.choice ~= "us" then
                CallChoose(self, provider, item.row.id, "us", item.row)
            end
        end
    end
    if self.frame and self.frame:IsShown() then self:Refresh(true) end
end

-- A table kept between sessions for the center's own questions: the first provider that lends one.
function C:Store()
    for _, p in ipairs(self.providers) do
        if type(p.Store) == "function" then
            local ok, t = pcall(p.Store)
            if ok and type(t) == "table" then return t end
        end
    end
    self.sessionStore = self.sessionStore or {}
    return self.sessionStore
end

---------------------------------------------------------------------------
-- The center's own questions: an EllesmereUI module and a whole addon made for the same job, both loaded
-- (EllesmereUI Nameplates and Plater). The one not picked is turned off for this character.
---------------------------------------------------------------------------

local MODULE_PAIRS = {
    { id = "nameplates", label = "f_nameplates", module = "EllesmereUINameplates",
        rivals = { "Plater", "Kui_Nameplates", "TidyPlates_ThreatPlates", "ThreatPlates", "NeatPlates", "TidyPlates" } },
    { id = "meters", label = "f_meters", module = "EllesmereUIDamageMeters", rivals = { "Details", "Skada", "Recount" } },
    { id = "unitframes", label = "f_unitframes", module = "EllesmereUIUnitFrames",
        rivals = { "ShadowedUnitFrames", "PitBull4", "Stuf", "UnhaltedUnitFrames" } },
    { id = "raidframes", label = "f_raidframes", module = "EllesmereUIRaidFrames",
        rivals = { "Cell", "Grid2", "VuhDo", "HealBot" } },
    { id = "actionbars", label = "f_actionbars", module = "EllesmereUIActionBars", rivals = { "Bartender4", "Dominos" } },
    { id = "chat", label = "f_chat", module = "EllesmereUIChat", rivals = { "Prat-3.0", "Chattynator" } },
    { id = "minimap", label = "f_minimap", module = "EllesmereUIMinimap", rivals = { "SexyMap", "BasicMinimap" } },
    { id = "tracker", label = "f_tracker", module = "EllesmereUIQuestTracker", rivals = { "!KalielsTracker" } },
    { id = "bags", label = "f_bags", module = "EllesmereUIBags",
        rivals = { "Bagnon", "Baganator", "AdiBags", "ArkInventory", "BetterBags", "Combuctor", "Sorted" } },
    { id = "groupfinder", label = "f_groupfinder", module = "EllesmereUIGroupFinder", rivals = { "PremadeGroupsFilter" } },
}
C.MODULE_PAIRS = MODULE_PAIRS

-- Short names where a title is long or odd.
local SHORT = {
    ["!KalielsTracker"] = "Kaliel's Tracker", ["Prat-3.0"] = "Prat", ["Kui_Nameplates"] = "KuiNameplates",
    TidyPlates_ThreatPlates = "Threat Plates", ThreatPlates = "Threat Plates", Details = "Details!",
    ShadowedUnitFrames = "Shadowed UF",
}

local function ShortName(folder)
    return SHORT[folder] or AddonTitle(folder)
end
C.ShortName = ShortName

C.pairPick = type(C.pairPick) == "table" and C.pairPick or {}

local function PairAsked()
    local store = C:Store()
    if type(store.pairsAsked) ~= "table" then store.pairsAsked = {} end
    return store.pairsAsked
end

local function PairRows()
    local rows = {}
    for _, pair in ipairs(MODULE_PAIRS) do
        if AddonLoaded(pair.module) then
            for _, rival in ipairs(pair.rivals) do
                if AddonLoaded(rival) then
                    local id = pair.id .. ":" .. rival
                    -- the button says "EllesmereUI" (the row names the job), the notes the module's full name
                    local pick = C.pairPick[id]
                    rows[#rows + 1] = { id = id, label = T(pair.label), us = "EllesmereUI", them = ShortName(rival),
                        usName = ShortName(pair.module), choice = pick, asked = PairAsked()[id] == true,
                        note = pick == nil and T("bothRun") or nil, offFolder = rival, ourFolder = pair.module }
                end
            end
        end
    end
    return rows
end

C:Register({
    folder = "~Modules", title = "EllesmereUI",
    Rows = PairRows,
    Choose = function(id, choice) C.pairPick[id] = choice end,
    MarkAsked = function(id) PairAsked()[id] = true end,
})

---------------------------------------------------------------------------
-- Widgets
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

local function Dim(fs) fs:SetTextColor(STYLE.dim[1], STYLE.dim[2], STYLE.dim[3], 1) end

-- A flat button; `selected` fills it with the accent.
local function FlatButton(parent, label, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 110, height or 22)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.label = Text(b, "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    b.label:SetJustifyH("CENTER")
    if b.label.SetWordWrap then b.label:SetWordWrap(false) end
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
            Dim(self.label)
        end
    end
    b:SetScript("OnEnter", function(self)
        if not self.selected then
            Border(self, { STYLE.accent[1], STYLE.accent[2], STYLE.accent[3], 0.7 })
            self.label:SetTextColor(STYLE.text[1], STYLE.text[2], STYLE.text[3], 1)
        end
    end)
    b:SetScript("OnLeave", function(self) self:SetSelected(self.selected) end)
    b:SetSelected(false)
    return b
end
C.FlatButton = FlatButton

-- A borderless text button (secondary actions): dim, white on hover.
local function LinkButton(parent, label)
    local b = CreateFrame("Button", nil, parent)
    b.label = Text(b, "GameFontHighlightSmall", STYLE.dim)
    b.label:SetPoint("CENTER")
    function b:SetLabel(text)
        self.label:SetText(text)
        self:SetSize(math.ceil(self.label:GetStringWidth()) + 12, 22)
    end
    b:SetScript("OnEnter", function(self) self.label:SetTextColor(1, 1, 1, 1) end)
    b:SetScript("OnLeave", function(self) Dim(self.label) end)
    b:SetLabel(label)
    return b
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local WIDTH, PAD = 600, 16
local BODY = WIDTH - 2 * PAD        -- width of the list; its scroll bar sits in the right margin
local SIDE = 140                   -- width of one half of the "who does it" switch
local MAXVIEW, FOOT = 430, 50

-- The list's scroll bar: a thin thumb that follows the wheel and can be dragged.
local function UpdateBar(f)
    local view, total = f.viewHeight or 1, f.body:GetHeight()
    local max = math.max(0, total - view)
    if max <= 0 then
        f.track:Hide()
        f.scroll:SetVerticalScroll(0)
        return
    end
    f.track:Show()
    local thumb = math.max(24, view * view / total)
    f.thumb:SetHeight(thumb)
    local pos = (view - thumb) * (f.scroll:GetVerticalScroll() / max)
    f.thumb:ClearAllPoints()
    f.thumb:SetPoint("TOP", f.track, "TOP", 0, -pos)
end

local function ScrollTo(f, value)
    local max = math.max(0, f.body:GetHeight() - (f.viewHeight or 1))
    f.scroll:SetVerticalScroll(math.min(max, math.max(0, value)))
    UpdateBar(f)
end

local function CreateScrollBar(f)
    f.track = CreateFrame("Frame", nil, f)
    f.track:SetWidth(4)
    f.track:SetPoint("TOPLEFT", f.scroll, "TOPRIGHT", 6, 0)
    f.track:SetPoint("BOTTOMLEFT", f.scroll, "BOTTOMRIGHT", 6, 0)
    f.track.bg = f.track:CreateTexture(nil, "BACKGROUND")
    f.track.bg:SetAllPoints()
    Fill(f.track.bg, STYLE.panel)
    f.thumb = CreateFrame("Frame", nil, f.track)
    f.thumb:SetWidth(4)
    f.thumb.bg = f.thumb:CreateTexture(nil, "ARTWORK")
    f.thumb.bg:SetAllPoints()
    Fill(f.thumb.bg, STYLE.border)
    f.thumb:EnableMouse(true)
    f.thumb:SetScript("OnEnter", function(t) Fill(t.bg, STYLE.accent) end)
    f.thumb:SetScript("OnLeave", function(t) if not t.drag then Fill(t.bg, STYLE.border) end end)
    f.thumb:SetScript("OnMouseDown", function(t)
        local _, y = GetCursorPosition()
        t.drag = { y = y / t:GetEffectiveScale(), scroll = f.scroll:GetVerticalScroll() }
    end)
    f.thumb:SetScript("OnMouseUp", function(t)
        t.drag = nil
        Fill(t.bg, STYLE.border)
    end)
    f.thumb:SetScript("OnUpdate", function(t)
        if not t.drag then return end
        local _, y = GetCursorPosition()
        local view, total = f.viewHeight or 1, f.body:GetHeight()
        local room = view - t:GetHeight()
        if room <= 0 then return end
        local moved = t.drag.y - y / t:GetEffectiveScale()
        ScrollTo(f, t.drag.scroll + moved * (total - view) / room)
    end)
    f.track:Hide()
end

function C:Create()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "MonraConflictCenterFrame", UIParent)
    f:SetSize(WIDTH, 300)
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
    f.sub:SetWidth(WIDTH - 2 * PAD - 24)
    f.sub:SetText(T("sub"))

    f.closeX = FlatButton(f, "X", 22, 22)
    f.closeX:SetPoint("TOPRIGHT", -10, -10)
    f.closeX:SetScript("OnClick", function() f:Hide() end)

    f.scroll = CreateFrame("ScrollFrame", nil, f)
    f.scroll:SetPoint("TOPLEFT", PAD, -70)
    f.scroll:SetPoint("BOTTOMRIGHT", -PAD, FOOT + 6)
    f.body = CreateFrame("Frame", nil, f.scroll)
    f.body:SetSize(BODY, 10)
    f.scroll:SetScrollChild(f.body)
    f.scroll:EnableMouseWheel(true)
    f.scroll:SetScript("OnMouseWheel", function(s, delta) ScrollTo(f, s:GetVerticalScroll() - delta * 40) end)
    CreateScrollBar(f)

    f.footLine = f:CreateTexture(nil, "ARTWORK")
    f.footLine:SetPoint("BOTTOMLEFT", PAD, FOOT)
    f.footLine:SetPoint("BOTTOMRIGHT", -PAD, FOOT)
    f.footLine:SetHeight(1)
    Fill(f.footLine, STYLE.border)
    f.close = FlatButton(f, T("close"), 110, 24)
    f.close:SetPoint("BOTTOMRIGHT", -PAD, 13)
    f.close:SetScript("OnClick", function() f:Hide() end)
    f.reload = FlatButton(f, T("reload"), 120, 24)
    f.reload:SetPoint("RIGHT", f.close, "LEFT", -8, 0)
    f.reload:SetSelected(true)
    f.reload:SetScript("OnClick", function()
        if C_UI and C_UI.Reload then C_UI.Reload() elseif ReloadUI then ReloadUI() end
    end)
    f.reloadNote = Text(f, "GameFontHighlightSmall", STYLE.accent)
    f.reloadNote:SetPoint("LEFT", f, "BOTTOMLEFT", PAD, 13 + 12)
    f.reloadNote:SetPoint("RIGHT", f.reload, "LEFT", -8, 0)
    f.reloadNote:SetText(T("reloadNote"))

    f.pool = {}
    if UISpecialFrames then tinsert(UISpecialFrames, "MonraConflictCenterFrame") end
    f:Hide()
    self.frame = f
    return f
end

-- A section caption: title, how many open questions, a line under it; an addon's caption may carry its
-- "<addon> for all" button (`all` = its label, `onAll` = its click).
local function Header(f, i, y, text, count, all, onAll)
    local h = f.pool["h" .. i]
    if not h then
        h = CreateFrame("Frame", nil, f.body)
        h:SetHeight(24)
        h.text = Text(h, "GameFontNormal", STYLE.accent)
        h.text:SetPoint("BOTTOMLEFT", 0, 6)
        h.count = Text(h, "GameFontHighlightSmall", STYLE.dim)
        h.count:SetPoint("LEFT", h.text, "RIGHT", 8, 0)
        h.line = h:CreateTexture(nil, "ARTWORK")
        h.line:SetPoint("BOTTOMLEFT")
        h.line:SetPoint("BOTTOMRIGHT")
        h.line:SetHeight(1)
        Fill(h.line, STYLE.border)
        h.all = LinkButton(h, "")
        h.all:SetPoint("BOTTOMRIGHT", 0, 3)
        f.pool["h" .. i] = h
    end
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", 0, -y)
    h:SetPoint("TOPRIGHT", 0, -y)
    h.text:SetText(text)
    h.count:SetText(count and count > 0 and tostring(count) or "")
    if all then
        h.all:SetLabel(all)
        h.all:SetScript("OnClick", onAll)
    end
    h.all:SetShown(all ~= nil)
    h:Show()
    return y + 24 + 6
end

local function RowFrame(f, key)
    local r = f.pool[key]
    if r then return r, false end
    r = CreateFrame("Frame", nil, f.body)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.mark = r:CreateTexture(nil, "ARTWORK")
    r.mark:SetPoint("TOPLEFT")
    r.mark:SetPoint("BOTTOMLEFT")
    r.mark:SetWidth(2)
    Fill(r.mark, STYLE.accent)
    r.label = Text(r, "GameFontHighlight")
    r.note = Text(r, "GameFontHighlightSmall", STYLE.dim)
    r.hint = Text(r, "GameFontHighlightSmall", STYLE.accent)
    r.owner = Text(r, "GameFontHighlightSmall", STYLE.good)
    r.owner:SetJustifyH("RIGHT")
    r.offs = Text(r, "GameFontHighlightSmall", STYLE.dim)
    r.offs:SetJustifyH("RIGHT")
    if r.owner.SetWordWrap then r.owner:SetWordWrap(false); r.offs:SetWordWrap(false) end
    f.pool[key] = r
    return r, true
end

local function Place(r, y)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", 0, -y)
    r:SetPoint("TOPRIGHT", 0, -y)
    r:Show()
end

-- A question or a choice: the feature and why on the left, the "who does it" switch on the right.
local function ChoiceRow(center, f, i, y, item, open)
    local r, new = RowFrame(f, "r" .. i)
    if new or not r.us then
        r.us = FlatButton(r, "", SIDE, 24)
        r.them = FlatButton(r, "", SIDE, 24)
        r.them:SetPoint("TOPRIGHT", -10, -9)
        r.us:SetPoint("RIGHT", r.them, "LEFT", 1, 0)
        r.again = LinkButton(r, T("again"))
        r.again:SetPoint("RIGHT", r.us, "LEFT", -6, 0)
    end
    local row, p = item.row, item.provider
    Place(r, y)
    Fill(r.bg, STYLE.panel)
    Border(r, STYLE.border)
    r.mark:SetShown(open and row.choice == nil)
    r.owner:Hide(); r.offs:Hide()
    r.tip = nil
    r:EnableMouse(false)
    r:SetScript("OnEnter", nil)
    r:SetScript("OnLeave", nil)

    r.us.label:SetText(tostring(row.us or p.title or "?"))
    r.them.label:SetText(tostring(row.them or "?"))
    r.us:SetSelected(row.choice == "us")
    r.them:SetSelected(row.choice == "them")
    r.us:SetScript("OnClick", function() center:Choose(p, row.id, "us", row) end)
    r.them:SetScript("OnClick", function() center:Choose(p, row.id, "them", row) end)
    r.again:SetScript("OnClick", function() center:Choose(p, row.id, nil, row) end)
    r.us:Show(); r.them:Show()
    r.again:SetShown(row.choice ~= nil)

    local left = 12
    local textW = BODY - left - 10 - 2 * SIDE - 12 - (row.choice ~= nil and (r.again:GetWidth() + 6) or 0)
    r.label:ClearAllPoints()
    r.label:SetPoint("TOPLEFT", left, -9)
    r.label:SetWidth(textW)
    r.label:SetText(tostring(row.label or row.feature or row.id))
    r.label:SetTextColor(STYLE.text[1], STYLE.text[2], STYLE.text[3], 1)
    local textH = r.label:GetStringHeight()
    local note, hint = row.note, row.hint
    -- a whole addon stops with a pick: say which, before and after
    local usName, themName = row.usName or row.us or p.title, row.themName or row.them
    local pending = (row.offFolder and center.pendingOff[row.offFolder] and themName)
        or (row.ourFolder and center.pendingOff[row.ourFolder] and usName)
    local still = (row.choice == "us" and row.offFolder and AddonLoaded(row.offFolder) and themName)
        or (row.choice == "them" and row.ourFolder and AddonLoaded(row.ourFolder) and usName)
    if pending then
        hint = string.format(T("offAfterReload"), tostring(pending))
    elseif still then
        -- turned back on by hand since: the same pick turns it off again
        local pick = row.choice == "us" and (row.us or p.title) or row.them
        hint = string.format(T("stillOn"), tostring(still), tostring(pick))
    elseif row.choice == nil and (row.offFolder or row.ourFolder) then
        local more = (row.offFolder and row.ourFolder) and T("turnsOff")
            or string.format(T("pickOff"), tostring(row.us or p.title), tostring(themName))
        note = note and (note .. " " .. more) or more
    end
    r.note:ClearAllPoints()
    r.note:SetPoint("TOPLEFT", r.label, "BOTTOMLEFT", 0, -3)
    r.note:SetWidth(textW)
    r.note:SetText(note or "")
    r.note:SetShown(note ~= nil)
    if note then textH = textH + 3 + r.note:GetStringHeight() end
    if textH < 24 then
        -- a short text sits level with the switch
        r.label:SetPoint("TOPLEFT", left, -(9 + math.floor((24 - textH) / 2)))
    end
    local h = math.max(9 + 24 + 9, 9 + textH + 9)
    r.hint:ClearAllPoints()
    if hint then
        r.hint:SetPoint("TOPLEFT", left, -(h - 3))
        r.hint:SetWidth(BODY - left - 10)
        r.hint:SetText(tostring(hint))
        r.hint:Show()
        h = h - 3 + r.hint:GetStringHeight() + 9
    else
        r.hint:Hide()
    end
    r:SetHeight(h)
    if type(p.MarkAsked) == "function" and not row.asked then pcall(p.MarkAsked, row.id) end
    return y + h + 6
end

local function ShowNote(r)
    if not (GameTooltip and r.tip) then return end
    GameTooltip:SetOwner(r, "ANCHOR_RIGHT")
    GameTooltip:SetText(r.tip, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

local function HideNote()
    if GameTooltip then GameTooltip:Hide() end
end

-- An automatic one: one line, the feature on the left, who does it (and instead of whom) on the right; the
-- providers' notes in a tooltip.
local function AutoRow(f, i, y, item, odd)
    local r = RowFrame(f, "r" .. i)
    local row = item.row
    Place(r, y)
    Fill(r.bg, odd and STYLE.panel or STYLE.panelHi)
    Border(r, STYLE.bg)
    r.mark:Hide()
    r.note:Hide(); r.hint:Hide()
    if r.us then r.us:Hide(); r.them:Hide(); r.again:Hide() end

    -- right side: who does it (green), then instead of whom (dim)
    local maxW = math.floor(BODY * 0.6)
    r.offs:ClearAllPoints()
    r.offs:SetPoint("RIGHT", -10, 0)
    r.offs:SetWidth(0)
    r.offs:SetText(#item.offs > 0 and string.format(T("insteadOf"), table.concat(item.offs, ", ")) or "")
    local offsW = #item.offs > 0 and math.min(math.ceil(r.offs:GetStringWidth()) + 2, maxW - 60) or 0
    r.offs:SetWidth(math.max(offsW, 1))
    r.offs:SetShown(offsW > 0)
    r.owner:ClearAllPoints()
    if offsW > 0 then r.owner:SetPoint("RIGHT", r.offs, "LEFT", -6, 0) else r.owner:SetPoint("RIGHT", -10, 0) end
    r.owner:SetWidth(0)
    r.owner:SetText(item.owner)
    r.owner:Show()
    local ownerW = math.min(math.ceil(r.owner:GetStringWidth()) + 2, maxW - offsW)
    r.owner:SetWidth(ownerW)
    ownerW = ownerW + (offsW > 0 and offsW + 6 or 0)
    r.label:ClearAllPoints()
    r.label:SetPoint("LEFT", 12, 0)
    r.label:SetWidth(BODY - 12 - 10 - ownerW - 12)
    if r.label.SetWordWrap then r.label:SetWordWrap(false) end
    r.label:SetText(tostring(row.label or row.feature or row.id))
    r.label:SetTextColor(STYLE.text[1], STYLE.text[2], STYLE.text[3], 1)
    r:SetHeight(28)
    r.tip = row.note and tostring(row.note) or nil
    r:EnableMouse(r.tip ~= nil)
    r:SetScript("OnEnter", ShowNote)
    r:SetScript("OnLeave", HideNote)
    return y + 28
end

-- Lays the rows out: one section per addon (its open questions first, then its answers), the automatic hand-overs
-- last. `keep` (after a click) keeps every row and section where it was when the window opened and keeps the
-- scroll position, so nothing jumps away under the mouse; a fresh open sorts again.
function C:Refresh(keep)
    local f = self:Create()
    for _, w in pairs(f.pool) do
        w:Hide()
        if w.label and w.label.SetWordWrap then w.label:SetWordWrap(true) end
    end
    local ask, chosen, auto = self:Collect()
    local items = {}
    for _, list in ipairs({ ask, chosen }) do
        for _, item in ipairs(list) do items[#items + 1] = item end
    end
    local order = keep and self.order or nil
    for n, item in ipairs(items) do item.n = n end
    if order then
        table.sort(items, function(a, b)
            local oa, ob = order[a.key] or math.huge, order[b.key] or math.huge
            if oa ~= ob then return oa < ob end
            return a.n < b.n
        end)
    else
        -- addons with open questions first, then by folder; in each, open questions first
        local hasOpen = {}
        for _, item in ipairs(items) do
            if item.row.choice == nil then hasOpen[item.provider] = true end
        end
        table.sort(items, function(a, b)
            if a.provider ~= b.provider then
                local qa, qb = hasOpen[a.provider] and 0 or 1, hasOpen[b.provider] and 0 or 1
                if qa ~= qb then return qa < qb end
                return a.provider.folder < b.provider.folder
            end
            local ca, cb = a.row.choice == nil and 0 or 1, b.row.choice == nil and 0 or 1
            if ca ~= cb then return ca < cb end
            return a.n < b.n
        end)
    end
    self.order = {}
    local groups, byProvider = {}, {}
    for n, item in ipairs(items) do
        self.order[item.key] = n
        local g = byProvider[item.provider]
        if not g then
            g = { provider = item.provider, items = {}, open = 0, notUs = 0 }
            byProvider[item.provider] = g
            groups[#groups + 1] = g
        end
        g.items[#g.items + 1] = item
        if item.row.choice == nil then g.open = g.open + 1 end
        if item.row.choice ~= "us" then g.notUs = g.notUs + 1 end
    end

    local y, hi, ri = 0, 0, 0
    for _, g in ipairs(groups) do
        local p = g.provider
        local title = tostring(p.title or p.folder)
        local all, onAll
        if #g.items >= 2 and g.notUs > 0 then
            all = string.format(T("allTo"), title)
            onAll = function() self:ChooseAllFor(p) end
        end
        hi = hi + 1
        y = Header(f, hi, y, title, g.open, all, onAll)
        for _, item in ipairs(g.items) do
            ri = ri + 1
            y = ChoiceRow(self, f, ri, y, item, true)
        end
        y = y + 8
    end
    if #auto > 0 then
        hi = hi + 1
        y = Header(f, hi, y, T("auto"), #auto)
        for n, item in ipairs(auto) do
            ri = ri + 1
            y = AutoRow(f, ri, y, item, n % 2 == 1)
        end
        y = y + 8
    end
    if not f.empty then
        f.empty = Text(f.body, "GameFontHighlight", STYLE.dim)
        f.empty:SetPoint("TOPLEFT", 0, -8)
        f.empty:SetText(T("none"))
    end
    f.empty:SetShown(y == 0)
    if y > 0 then y = y - 8 end
    local content = math.max(y, 36)
    f.body:SetHeight(content)

    -- The window fits its list, up to a limit; the list scrolls past it.
    local head = PAD + f.title:GetStringHeight() + 6 + f.sub:GetStringHeight() + 14
    f.scroll:ClearAllPoints()
    f.scroll:SetPoint("TOPLEFT", PAD, -head)
    f.scroll:SetPoint("BOTTOMRIGHT", -PAD, FOOT + 10)
    local screen = UIParent and UIParent:GetHeight() or 0
    local room = screen > 0 and (screen - head - FOOT - 10 - 60) or MAXVIEW
    f.viewHeight = math.min(content, MAXVIEW, math.max(120, room))
    f:SetHeight(head + f.viewHeight + 10 + FOOT)
    ScrollTo(f, keep and f.scroll:GetVerticalScroll() or 0)

    local reload = self.needReload and true or false
    f.reload:SetShown(reload)
    f.reloadNote:SetShown(reload)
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
    -- New: never shown, or not open at the last login (a conflict that went away and came back). The first login
    -- with this list counts every open question as new.
    local store = self:Store()
    local last = type(store.openNow) == "table" and store.openNow or nil
    local now, unasked = {}, 0
    for _, item in ipairs(ask) do
        if item.row.choice == nil then
            now[item.key] = true
            if not item.row.asked or not (last and last[item.key]) then unasked = unasked + 1 end
        end
    end
    store.openNow = now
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

-- Picks whose addon should be off but still runs: turned off again, once per character. Before MINOR 4 the addon
-- was named by the character's name, which the game's AddOns list ignores, so those picks never took effect.
function C:RepairPicks()
    local store = self:Store()
    if store.picksFixed then return 0 end
    store.picksFixed = true
    local fixed = 0
    local _, chosen = self:Collect()
    for _, item in ipairs(chosen) do
        local row = item.row
        local folder = (row.choice == "us" and row.offFolder) or (row.choice == "them" and row.ourFolder) or nil
        if folder and AddonLoaded(folder) and not self.pendingOff[folder] and self:SetAddonOn(folder, false) then
            fixed = fixed + 1
        end
    end
    return fixed
end

-- Looks for new questions now: the login line in chat for new notes, the window for a new question (an open window
-- just shows the new rows). Held back in combat and while a provider is busy.
function C:Recheck()
    if not self.ready then return end
    if InCombatLockdown and InCombatLockdown() then
        self.waitCombat = true
        return
    end
    if self:Busy() then return end
    local unasked = self:Announce()
    if self.frame and self.frame:IsShown() then
        self:Refresh(true)
    elseif unasked > 0 then
        self:Open()
    end
end

-- A recheck a moment later: a burst of addons loading or settings changing asks once.
function C:RecheckSoon(delay)
    if self.recheckQueued then return end
    if not (C_Timer and C_Timer.After) then return self:Recheck() end
    self.recheckQueued = true
    C_Timer.After(delay or 2, function()
        local center = _G.MonraConflictCenter
        if type(center) ~= "table" then return end
        center.recheckQueued = false
        center:Recheck()
    end)
end

local RECHECK_EVERY = 10   -- seconds, out of combat: settings changed in another addon's options show up too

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
        self.ready = true
        local fixed = self:RepairPicks()
        local unasked = self:Announce()
        if unasked > 0 or fixed > 0 then self:Open() end
        if not self.ticker and C_Timer and C_Timer.NewTicker then
            self.ticker = C_Timer.NewTicker(RECHECK_EVERY, function()
                local center = _G.MonraConflictCenter
                if type(center) == "table" and center.Recheck then center:Recheck() end
            end)
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(6, run) else run() end
end

-- The newest copy sets the events and handler, also on a frame an older copy made.
if not C.events and CreateFrame then C.events = CreateFrame("Frame") end
if C.events then
    C.events:RegisterEvent("PLAYER_LOGIN")
    C.events:RegisterEvent("PLAYER_REGEN_ENABLED")
    C.events:RegisterEvent("ADDON_LOADED")
    -- Looks the center up again on every event: a newer copy loaded later takes over these calls.
    C.events:SetScript("OnEvent", function(_, event)
        local center = _G.MonraConflictCenter
        if type(center) ~= "table" then return end
        if event == "PLAYER_LOGIN" then
            center:OnLogin()
        elseif event == "ADDON_LOADED" then
            -- an addon loaded during play (on demand): its conflicts may be new
            if center.ready and center.RecheckSoon then center:RecheckSoon(2) end
        elseif center.waitCombat then
            center.waitCombat = false
            if center.ready and center.Recheck then
                center:Recheck()
            else
                local unasked = center:Announce()
                if unasked > 0 then center:Open() end
            end
        end
    end)
end
