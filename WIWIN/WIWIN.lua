-- WIWIN.lua
--
-- MoneyMoney Web Banking Extension fuer WIWIN Crowdinvesting.
--
-- WICHTIG -- WIWIN hat zwei getrennte Investorenzugaenge:
--   invest.wiwin.de  = WIWIN-Kundenportal, betrieben vom Partner Portagon.
--                      Wertpapiere ueber die Portagon-Zeichnungsstrecke mit
--                      Depot/Verrechnungskonto bei der Baader Bank (z.B.
--                      Namensaktien, ELTIF, Fonds).  -> DIESE EXTENSION.
--   wiwin-invest.de  = WIWINs eigene Plattform (seit Ende 2023): digitale
--                      Wertpapiere im WIWIN-Wallet.  -> NICHT abgedeckt.
--   Beide haben eigene Zugangsdaten; Investitionen sind nur in jeweils einem
--   Portal sichtbar. Zugangsdaten = E-Mail und Passwort von invest.wiwin.de.
--
-- Bildet das Portfolio als Depot bei der Baader Bank ab: eine Position je
-- Investition (aktueller Bestandswert, inkl. ISIN, Finanzinstrument, Kaufdatum,
-- Vertragsnummer) und optional das Guthaben des Verrechnungskontos (auch
-- negativ, z.B. nach Gebuehrenbelastung). Nichts ist fest verdrahtet --
-- Projekte, Betraege, IDs, ISINs, Bankdaten werden aus den Portalseiten
-- gelesen; funktioniert daher auch mit vielen oder andersartigen Positionen.
--
-- FUNKTIONSWEISE
--   1. GET  /investor/login                    -> CSRF-Token (authenticity_token)
--   2. POST /investor/login                    -> Session-Cookie (Rails/Devise),
--        Weiterleitung auf die Startseite /investor/account/home
--   3. GET  /investor/account/investments?status=active&page=N
--        (alle Seiten; optional auch status=finished) -> Tabelle mit ID,
--        Projekt, Vertragsnummer, Investitionsbetrag, Datum, Status; dazu die
--        Kachel "Bestandswert" als Plausibilitaetspruefung (nur Warnung)
--   4. GET  /investor/account/investments/ID   -> Detaildaten (Bestandswert,
--        ISIN, Emittent, Finanzinstrument); bei Fehler Rueckfall auf Zeile aus 3
--   5. Guthaben + IBAN des Verrechnungskontos, gesucht von den geladenen
--        Seiten aus: erst auf ihnen selbst, dann auf der verlinkten Seite
--        "Investieren" (/investor/account/listings), dann in Fragmenten, die
--        diese Seiten fuer das Guthaben nachladen. Nicht gefunden: Depot ohne
--        Guthaben, Hinweis im Protokoll.
--
-- WICHTIG: Antwortet der Server mit einem HTTP-Fehler (404, 500 ...), bricht
-- MoneyMoney den ganzen Abruf ab -- pcall faengt das nicht ab. Die Extension
-- ruft deshalb ausser Login und Investitionsliste nur Adressen ab, die das
-- Portal auf einer bereits geladenen Seite selbst verlinkt, nie eine fest
-- eingetragene Unterseite, die nach einem Umbau fehlen koennte. (Bis 1.05
-- waren es account_balance.turbo_stream und overview; beide gibt es seit dem
-- Umbau des Portals Ende 2026 nicht mehr.)
--
-- MoneyMoney speichert den Depotbestand bei jedem Rundruf lokal -> Wertverlauf
-- ab sofort (kein rueckwirkender Verlauf moeglich).
--
-- Nicht im Portal-HTML enthalten (nur im Zeichnungsschein-PDF): Stueckzahl und
-- Stueckpreis. Werden gesetzt, sobald eine Investition sie anzeigt; sonst wird
-- der Gesamtwert (Bestandswert) gefuehrt.
--
-- INSTALLATION
--   Signierte Version: einfach in den Extensions-Ordner legen.
--   Unsigniert (Eigenbau): MoneyMoney > Einstellungen > Extensions >
--     "Digitale Signatur von Extensions ueberpruefen" deaktivieren.
--   Ordner: MoneyMoney > Hilfe > Datenbank im Finder zeigen > "Extensions".
--   Danach: Konto hinzufuegen > Andere > WIWIN Crowdinvesting
--
-- Fehlersuche: DEBUG unten auf true setzen, dann Fenster > Protokollfenster.
-- Lizenz: CC0 1.0 (Public-Domain-Freigabe). Soweit rechtlich moeglich, wird
-- auf alle Urheber- und verwandten Rechte an dieser Software verzichtet. Sie
-- wird OHNE JEDE GEWAEHR bereitgestellt. Lizenztext:
-- https://creativecommons.org/publicdomain/zero/1.0/
-- Keine Verbindung zur WIWIN GmbH, Portagon, Baader Bank oder MRH applications.

WebBanking{
  version     = 1.06,
  url         = "https://invest.wiwin.de/investor/login",
  services    = {"WIWIN Crowdinvesting"},
  -- Die Beschreibung erscheint im Kontoeinrichtungs-Dialog direkt bei der
  -- Eingabe der Zugangsdaten -- der naechstmoegliche Ort fuer einen Hinweis
  -- (MoneyMoney bietet keinen eigenen Popup-Mechanismus beim Login).
  description = "Portfolio aus dem WIWIN-Kundenportal invest.wiwin.de (Partner Portagon): " ..
                "Wertpapiere mit Depot/Verrechnungskonto bei der Baader Bank. " ..
                "NICHT fuer WIWINs eigene Plattform wiwin-invest.de (Wallet). " ..
                "Zugangsdaten: E-Mail und Passwort von invest.wiwin.de."
}

-- ---------------------------------------------------------------------------
-- Konfiguration
-- ---------------------------------------------------------------------------

-- Guthaben des Verrechnungskontos (Baader Bank) mit abbilden. Auch ein
-- negativer Stand (z.B. -0,29 EUR nach Gebuehrenbelastung) wird uebernommen.
local INCLUDE_CASH = true

-- Guthaben als EIGENES Konto (Girokonto mit IBAN) statt als Position im Depot.
-- Sinnvoll, wenn das Verrechnungskonto regelmaessig bewegt wird oder negativ ist.
local SEPARATE_CASH_ACCOUNT = false

-- Auch beendete / vollstaendig zurueckgezahlte Investitionen abrufen
-- (Portal-Filter "beendete Investitionen"). Standard aus.
local INCLUDE_REPAID = false

-- Zusatzinfos (Finanzinstrument, Vertragsnummer) an den Positionsnamen
-- anhaengen. Die ISIN steht ohnehin im eigenen Feld der Depotposition.
local RICH_NAMES = true

-- Detailseite je Investition laden (liefert Bestandswert, ISIN, Emittent).
-- false: nur die Listenseite verwenden (schneller; Wert = Investitionsbetrag,
-- keine ISIN). Bei Fehlern auf der Detailseite wird automatisch die Zeile
-- der Liste verwendet.
local FETCH_DETAILS = true

-- Ausfuehrliche Protokollausgaben zur Fehlersuche. Standard aus.
local DEBUG = false

local BASE         = "https://invest.wiwin.de"
local LOGIN_URL    = BASE .. "/investor/login"
local INVEST_LIST  = BASE .. "/investor/account/investments"
local LISTINGS     = "/investor/account/listings"   -- Seite "Investieren"

-- Beschriftungen, an denen das Guthaben des Verrechnungskontos steht
-- (Reihenfolge = Prioritaet)
local CASH_LABELS = {
  "Verfügbares Guthaben", "Verfuegbares Guthaben", "Verfügbarer Betrag",
  "Guthaben", "Kontostand", "Kontosaldo", "Saldo", "Verrechnungskonto"
}
-- Teile einer verlinkten Adresse, die auf ein Guthaben-Fragment deuten
local CASH_HINTS = {"balance", "guthaben", "verrechnung", "cash", "wallet", "clearing"}
-- Hoechstens so viele solcher Fragmente abrufen
local MAX_CASH_FETCHES = 3

local CURRENCY      = "EUR"
local DEPOT_NUMBER  = "WIWIN-PORTFOLIO"
local CASH_NUMBER   = "WIWIN-CASH"
local MAX_PAGES     = 50      -- Sicherheitsgrenze fuer die Seitenschleife
local ITEMS_PER_PAGE = 50     -- Portal-Standard ist 10; weniger Requests

-- Feldbezeichnungen fuer den aktuellen Positionswert (Reihenfolge = Prioritaet).
-- Deckt Aktie, Nachrangdarlehen, Fonds/ELTIF ab; erweiterbar.
local VALUE_LABELS = {
  "Bestandswert",
  "Aktueller Wert",
  "Aktueller Bestandswert",
  "Anlagebetrag",
  "Anlagesumme",
  "Nominalbetrag",
  "Investitionsbetrag"
}

-- ---------------------------------------------------------------------------
-- Zustand
-- ---------------------------------------------------------------------------

local connection = nil
local portfolio  = nil
local homeHtml   = nil   -- Startseite nach dem Login
local listHtml   = nil   -- erste Seite der Investitionsliste
local fetched    = {}    -- Pfad -> HTML (oder false) der nachgeladenen Seiten

-- ---------------------------------------------------------------------------
-- HTTP
-- ---------------------------------------------------------------------------

local function dbg (...) if DEBUG then print(...) end end

local function conn ()
  if connection == nil then
    connection = Connection()
    connection.language  = "de-DE"
    connection.useragent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " ..
                           "AppleWebKit/537.36 (KHTML, like Gecko) " ..
                           "Chrome/126.0.0.0 Safari/537.36"
  end
  return connection
end

local function headerValue (headers, name)
  if type(headers) ~= "table" then return nil end
  name = name:lower()
  for k, v in pairs(headers) do
    if type(k) == "string" and k:lower() == name then return v end
  end
  return nil
end

local function resolveLocation (base, loc)
  if loc:match("^https?://") then return (loc:gsub("^http://", "https://")) end
  local origin = base:match("^(https?://[^/]+)") or BASE
  if loc:sub(1, 1) == "/" then return origin .. loc end
  return origin .. "/" .. loc
end

-- Request mit defensiver Redirect-Verfolgung (MoneyMoney folgt meist selbst)
local function request (method, url, body, contentType, headers)
  local content, charset, mimeType, filename, respHeaders =
    conn():request(method, url, body, contentType, headers)

  local hops, current = 0, url
  while hops < 10 do
    local loc = headerValue(respHeaders, "location")
    if loc == nil or loc == "" then break end
    hops = hops + 1
    current = resolveLocation(current, loc)
    content, charset, mimeType, filename, respHeaders =
      conn():request("GET", current, nil, nil, headers)
  end

  return content, respHeaders
end

-- GET, der bei Lua-Fehlern nil liefert. Gegen HTTP-Fehler hilft das nicht:
-- die beenden in MoneyMoney den Abruf (siehe Kopf) -- daher nur Adressen
-- abrufen, die das Portal selbst verlinkt.
local function safeGet (url, headers)
  local ok, content = pcall(function () return (request("GET", url, nil, nil, headers)) end)
  if ok and type(content) == "string" and content ~= "" then return content end
  dbg("Abruf fehlgeschlagen: " .. url)
  return nil
end

-- ---------------------------------------------------------------------------
-- Parser-Hilfsfunktionen
-- ---------------------------------------------------------------------------

local function decodeEntities (s)
  if type(s) ~= "string" then return s end
  s = s:gsub("&nbsp;", " "):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&apos;", "'")
       :gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&minus;", "-"):gsub("&euro;", "€")
  if utf8 and utf8.char then
    s = s:gsub("&#(%d+);", function (n)
      local ok, c = pcall(utf8.char, tonumber(n))
      return ok and c or ""
    end)
  end
  return (s:gsub("&amp;", "&"))
end

local function trim (s)
  return (tostring(s or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Sichtbaren Text aus einem HTML-Fragment ziehen
local function textOf (s)
  if type(s) ~= "string" then return nil end
  s = s:gsub("<svg.-</svg>", ""):gsub("<[^>]*>", " ")
  s = trim(decodeEntities(s))
  if s == "" then return nil end
  return s
end

-- "1.234,56 €" / "-0,29" / "−0,29" / "- 12,00" -> Zahl ; sonst nil.
-- Vorzeichen wird uebernommen (typografisches Minus U+2212 eingeschlossen).
local function parseEuro (s)
  if type(s) ~= "string" then return nil end
  s = s:gsub("\226\136\146", "-")                 -- U+2212 MINUS SIGN
  local sign, int, dec = s:match("([%-%+]?)%s*([%d%.]+),(%d%d)")
  if not int then return nil end
  local n = tonumber((int:gsub("%.", "")) .. "." .. dec)
  if n == nil then return nil end
  if sign == "-" then n = -n end
  return n
end

-- Ersten Geldbetrag NACH einer Beschriftung finden (Euro-Zeichen optional,
-- darf in eigenem span stehen; Vorzeichen wird erfasst).
local function moneyAfter (html, label)
  local pat = label:gsub("(%W)", "%%%1") .. ".-([%-\226\136\146]?%s*[%d%.]+,%d%d)"
  return parseEuro(html:match(pat) or "")
end

-- Wert einer Detailzeile: <strong>LABEL</strong> ... fw-bold> WERT </...
local function detailField (html, label)
  local pat = "<strong>%s*" .. label:gsub("(%W)", "%%%1") ..
              "%s*</strong>.-fw%-bold[^>]*>%s*(.-)%s*</"
  local v = html:match(pat)
  if v == nil then return nil end
  return textOf(v)
end

-- "08.07.26" / "08.07.2026" -> POSIX ; sonst nil
local function parseDate (s)
  if type(s) ~= "string" then return nil end
  local d, m, y = s:match("(%d%d?)%.(%d%d?)%.(%d%d%d?%d?)")
  if not d then return nil end
  y = tonumber(y); if y < 100 then y = 2000 + y end
  local ok, t = pcall(os.time, {year = y, month = tonumber(m), day = tonumber(d), hour = 12})
  if ok then return t end
  return nil
end

-- Deutsche IBAN (DE + 20 Ziffern) -> iban, BLZ, Kontonummer
local function ibanParts (html)
  if type(html) ~= "string" then return nil end
  local iban = html:match("(DE" .. string.rep("%d", 20) .. ")")
  if iban == nil then return nil end
  return iban, iban:sub(5, 12), iban:sub(13, 22)
end

-- CSRF-Token aus der Login-Seite (verstecktes Feld bevorzugt, sonst <meta>)
local function extractCsrf (html)
  if type(html) ~= "string" then return nil end
  return html:match('name="authenticity_token"%s+[^>]-value="([^"]+)"')
      or html:match('value="([^"]+)"%s+[^>]-name="authenticity_token"')
      or html:match('name="csrf%-token"%s+content="([^"]+)"')
      or html:match('content="([^"]+)"%s+name="csrf%-token"')
end

-- Flash-/Fehlermeldung einer Rails-Seite (fuer das Protokoll)
local function flashMessage (html)
  if type(html) ~= "string" then return nil end
  local m = html:match('class="[^"]*alert[^"]*"[^>]*>(.-)</div>')
         or html:match('class="[^"]*flash[^"]*"[^>]*>(.-)</div>')
         or html:match('class="[^"]*toast%-body[^"]*"[^>]*>(.-)</div>')
  return textOf(m)
end

-- ---------------------------------------------------------------------------
-- Datenextraktion
-- ---------------------------------------------------------------------------

-- Zeilen der Investitionsliste parsen -> { {id, name, contractNo, invested,
-- date, status}, ... }. Spaltenreihenfolge im Portal: Projekt, Vertragsnummer,
-- Investitionsbetrag, Datum, Status.
local function parseListRows (html)
  local rows = {}
  if type(html) ~= "string" then return rows end
  -- Nicht ueber "<tr ...>" matchen: Attributwerte enthalten ">" (z.B.
  -- data-action='click->table#...'). Stattdessen am Zeilen-Link ankern und
  -- bis zum naechsten </tr> lesen.
  local pos = 1
  while true do
    local s, e, id = html:find('data%-table%-url%-value="/investor/account/investments/(%d+)"', pos)
    if s == nil then break end
    local rowEnd = html:find("</tr>", e, true) or #html
    local body = html:sub(e + 1, rowEnd - 1)
    pos = rowEnd
    local cells = {}
    for cell in body:gmatch("<td[^>]*>(.-)</td>") do table.insert(cells, cell) end
    local row = {id = id}
    if #cells >= 1 then
      row.name = textOf(cells[1]:match('title="([^"]*)"')) or textOf(cells[1])
    end
    if #cells >= 2 then row.contractNo = textOf(cells[2]) end
    if #cells >= 3 then row.invested   = parseEuro(textOf(cells[3]) or "") end
    if #cells >= 4 then row.date       = parseDate(textOf(cells[4]) or "") end
    if #cells >= 5 then row.status     = textOf(cells[5]) end
    table.insert(rows, row)
  end
  return rows
end

-- Rueckfall: nur IDs aus Links (falls das Tabellenlayout sich aendert)
local function parseListLinks (html)
  local rows, seen = {}, {}
  if type(html) ~= "string" then return rows end
  for id in html:gmatch("/investor/account/investments/(%d+)") do
    if not seen[id] then seen[id] = true; table.insert(rows, {id = id}) end
  end
  return rows
end

local function hasNextPage (html)
  if type(html) ~= "string" then return false end
  local nextItem = html:match('<li[^>]*class="[^"]*page%-item[^"]*next[^"]*"')
  if nextItem == nil then return false end
  return nextItem:find("disabled", 1, true) == nil
end

-- Alle Seiten eines Status-Filters einsammeln (dedupliziert nach ID)
local function collectList (status, out, seen)
  for page = 1, MAX_PAGES do
    local url = string.format("%s?status=%s&page=%d&items=%d", INVEST_LIST, status, page, ITEMS_PER_PAGE)
    local html = safeGet(url)
    if html == nil then break end

    if status == "active" and page == 1 then listHtml = html end
    local rows = parseListRows(html)
    if #rows == 0 then rows = parseListLinks(html) end
    local added = 0
    for _, r in ipairs(rows) do
      if not seen[r.id] then
        seen[r.id] = true
        r.listStatus = status
        table.insert(out, r)
        added = added + 1
      end
    end
    dbg(string.format("Liste %s Seite %d: %d Zeile(n), %d neu", status, page, #rows, added))

    if added == 0 or not hasNextPage(html) then break end
  end
end

-- Detailseite parsen und mit der Listenzeile zusammenfuehren
local function parseInvestment (html, row)
  local inv = {
    id         = row.id,
    name       = row.name,
    contractNo = row.contractNo,
    amount     = row.invested,
    date       = row.date,
    status     = row.status,
    listStatus = row.listStatus,
    source     = "Liste"
  }
  if type(html) ~= "string" then return inv end

  local h3 = textOf(html:match("<h3[^>]*>(.-)</h3>"))
  if inv.name == nil then inv.name = h3 end

  local issuer = textOf(html:match("</h3>%s*<p[^>]*>(.-)</p>"))
  if issuer and issuer ~= inv.name then inv.issuer = issuer end

  local amount = nil
  for _, label in ipairs(VALUE_LABELS) do
    amount = moneyAfter(html, label)
    if amount ~= nil then break end
  end
  if amount ~= nil then inv.amount = amount; inv.source = "Detail" end

  inv.isin       = detailField(html, "ISIN") or inv.isin
  inv.instrument = detailField(html, "Finanzinstrument")
  inv.contractNo = detailField(html, "Vertragsnummer") or inv.contractNo
  inv.status     = detailField(html, "Status") or inv.status
  inv.date       = parseDate(detailField(html, "Investitionsdatum")) or inv.date

  -- Stueckzahl / Stueckpreis, falls die Seite sie zeigt (instrumentabhaengig)
  local qty = detailField(html, "Anzahl") or detailField(html, "Stückzahl")
              or detailField(html, "Stück") or detailField(html, "Anteile")
  if qty then
    local n = (qty:match("([%d%.]+)") or ""):gsub("%.", "")
    inv.quantity = tonumber(n)
  end
  local prc = detailField(html, "Kurs") or detailField(html, "Stückpreis")
              or detailField(html, "Preis je Anteil") or detailField(html, "Zeichnungspreis")
              or detailField(html, "Ausgabepreis")
  if prc then inv.price = parseEuro(prc) end

  return inv
end

-- ---------------------------------------------------------------------------
-- Verlinkte Adressen und Betraege an Beschriftungen
-- ---------------------------------------------------------------------------

-- Adressen unter /investor/account/, die eine Seite selbst verlinkt oder
-- nachlaedt (href, src, data-...-url/-src). Formular-Ziele (action) und per
-- POST/DELETE ausgeloeste Links zaehlen nicht: ein GET darauf ergaebe einen
-- HTTP-Fehler, und der bricht in MoneyMoney den Abruf ab.
-- Liefert {pfad, ...} und {pfad = turbo-frame-id} fuer nachgeladene Rahmen.
local function linkedPaths (html)
  local out, seen, frames = {}, {}, {}
  if type(html) ~= "string" then return out, frames end
  for pos, name, value in html:gmatch("()([%w%-:]+)=[\"'](/investor/account/[^\"']*)[\"']") do
    local n = name:lower()
    if n == "href" or n == "src"
       or (n:sub(1, 5) == "data-" and (n:find("url", 1, true) or n:find("src", 1, true))) then
      local before = html:sub(math.max(1, pos - 2000), pos)
      local tag = (before:match(".*(<[^<]*)$") or "") .. (html:match("^[^<]*", pos) or "")
      local t = tag:lower()
      if not (t:find("data-turbo-method", 1, true) or t:find("data-method", 1, true)) then
        local path = decodeEntities(value):gsub("#.*$", "")
        if path ~= "" and not seen[path] then
          seen[path] = true
          table.insert(out, path)
          if t:sub(1, 12) == "<turbo-frame" then frames[path] = t:match('%sid="([^"]+)"') end
        end
      end
    end
  end
  return out, frames
end

-- Aktionen (Abmelden, Widerruf, Loeschen, Formulare ...) nie abrufen
local function isAction (path)
  local p = path:lower()
  for _, w in ipairs({"logout", "revocation", "delete", "destroy", "cancel",
                      "withdraw", "password", "settings"}) do
    if p:find(w, 1, true) then return true end
  end
  for seg in p:gmatch("[^/%?&=%.]+") do
    if seg == "new" or seg == "edit" or seg == "create" or seg == "update" then return true end
  end
  return false
end

local function looksLikeCash (path)
  local p = path:lower()
  for _, w in ipairs(CASH_HINTS) do
    if p:find(w, 1, true) then return true end
  end
  return false
end

local function isPath (path, wanted)
  return path == wanted or path:sub(1, #wanted + 1) == wanted .. "?"
end

-- Sichtbare Textknoten eines HTML-Stuecks (leere und &nbsp; uebersprungen)
local function textNodes (chunk, startsInText)
  local out = {}
  local function add (s)
    s = trim(decodeEntities(s)):gsub("\226\136\146", "-")
    if s ~= "" then table.insert(out, s) end
  end
  if startsInText then add(chunk:match("^[^<]*")) end
  for s in chunk:gmatch(">([^<]*)") do add(s) end
  return out
end

-- Liegt Position s innerhalb eines Tags (Attributwert statt sichtbarem Text)?
local function insideTag (html, s)
  local chunk = html:sub(math.max(1, s - 3000), s)
  local lt = chunk:match(".*()<")
  local gt = chunk:match(".*()>")
  return lt ~= nil and (gt == nil or lt > gt)
end

local AMOUNT = "([%-%+]?%s*%d[%d%.]*,%d%d)"

-- Betrag, der unmittelbar an einer Beschriftung steht:
--   danach: naechster sichtbarer Text ("Bestandswert 1.234,56 €", auch ueber
--           leere Platzhalter hinweg),
--   davor:  Kachel mit der Zahl ueber der Beschriftung -- nur wenn die
--           Beschriftung allein steht und hoechstens drei Tags beide trennen
--           (sonst koennte es die letzte Zahl einer anderen Kachel sein).
-- Liefert Betrag und Fundstelle oder nil.
local function amountAtLabel (html, label)
  if type(html) ~= "string" then return nil end
  local pat = label:gsub("(%W)", "%%%1")
  local pos = 1
  while true do
    local s, e = html:find(pat, pos)
    if s == nil then return nil end
    pos = e + 1
    if not insideTag(html, s) then
      local after = textNodes(html:sub(e + 1, e + 1500), true)
      local first = after[1] and after[1]:gsub("^:%s*", "")
      local v = first and first:match("^" .. AMOUNT)
      if v then return parseEuro(v), s end

      local pre  = html:sub(math.max(1, s - 500), s - 1):match("[^>]*$") or ""
      local post = html:match("^[^<]*", e + 1) or ""
      if trim(decodeEntities(pre .. html:sub(s, e) .. post)) == label then
        local nodeStart = s - #pre
        local window = html:sub(math.max(1, nodeStart - 1500), nodeStart - 1)
        local prevText, prevEnd = nil, nil
        for p, raw in window:gmatch("()>([^<]*)") do
          local t = trim(decodeEntities(raw)):gsub("\226\136\146", "-")
          if t ~= "" then prevText, prevEnd = t, p + 1 + #raw end
        end
        if prevText then
          local bare = prevText:gsub("%s*€$", ""):gsub("%s*EUR$", "")
          local v = bare:match("^" .. AMOUNT .. "$")
          if v then
            local _, tags = window:sub(prevEnd):gsub("<", "")
            if tags <= 3 then return parseEuro(v), s end
          end
        end
      end
    end
  end
end

-- Deutsche IBAN (auch mit Leerzeichen) in der Naehe einer Fundstelle
local function ibanNear (html, at, radius)
  if type(html) ~= "string" then return nil end
  radius = radius or 2000
  local chunk = html:sub(math.max(1, (at or 1) - radius), (at or 1) + radius)
  for cand in chunk:gmatch("DE%d%d[%d ]+") do
    local iban = cand:gsub(" ", ""):sub(1, 22)
    if #iban == 22 and iban:match("^DE%d+$") then return ibanParts(iban) end
  end
  return nil
end

-- Guthaben (und IBAN daneben) auf einer Seite. "dedicated": ein Fragment,
-- das nur fuer das Guthaben nachgeladen wird -- dort zaehlen auch Betraege
-- ohne Beschriftung.
local function findCash (html, dedicated)
  if type(html) ~= "string" then return nil end
  for _, label in ipairs(CASH_LABELS) do
    local cash, at = amountAtLabel(html, label)
    if cash ~= nil then return cash, at end
  end
  if dedicated then
    local h = html:gsub("\226\136\146", "-"):gsub("&minus;", "-")
    local raw = h:match(AMOUNT .. "%s*<span[^>]*currency")
    if raw then return parseEuro(raw), h:find(raw, 1, true) end
    -- kleines Fragment mit genau einem Betrag
    local nodes, amounts = textNodes(h, true), {}
    local text = table.concat(nodes, " ")
    if #text < 2000 then
      for v in text:gmatch(AMOUNT) do table.insert(amounts, v) end
      if #amounts == 1 then return parseEuro(amounts[1]), 1 end
    end
  end
  return nil
end

-- Pfad abrufen, den eine geladene Seite verlinkt (jeder hoechstens einmal)
local function getLinked (path, frameId)
  if fetched[path] ~= nil then return fetched[path] or nil end
  local headers = {["Accept"] = "text/html, application/xhtml+xml"}
  if path:match("%.turbo_stream") then
    headers["Accept"] = "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"
  end
  if frameId then headers["Turbo-Frame"] = frameId end
  dbg("Lade verlinkte Seite " .. path .. (frameId and (" (Rahmen " .. frameId .. ")") or ""))
  local html = safeGet(BASE .. path, headers)
  fetched[path] = html or false
  return html
end

-- Guthaben + Bankdaten des Verrechnungskontos. Nur Seiten, die das Portal
-- selbst verlinkt: Startseite und Investitionsliste (schon geladen), die
-- Seite "Investieren" und Fragmente mit Guthaben-Hinweis im Pfad.
local function fetchBalance ()
  local function result (html, cash, at, where)
    dbg("Guthaben gefunden auf " .. where)
    local iban, blz, konto = ibanNear(html, at)
    return {cash = cash, iban = iban, blz = blz, konto = konto}
  end

  local pages = {}
  if homeHtml then table.insert(pages, {homeHtml, "Startseite"}) end
  if listHtml then table.insert(pages, {listHtml, "Investitionsliste"}) end
  for _, p in ipairs(pages) do
    local cash, at = findCash(p[1], false)
    if cash ~= nil then return result(p[1], cash, at, p[2]) end
  end

  local queue, queued, frameOf, listingsLinked = {}, {}, {}, false
  local function collect (html)
    local paths, frames = linkedPaths(html)
    for _, path in ipairs(paths) do
      if isPath(path, LISTINGS) then listingsLinked = true end
      if not queued[path] and looksLikeCash(path) and not isAction(path) then
        queued[path] = true
        frameOf[path] = frames[path]
        table.insert(queue, path)
      end
    end
  end
  for _, p in ipairs(pages) do collect(p[1]) end

  -- Seite "Investieren": laut Startseite der Ort des Verrechnungskontos
  if listingsLinked then
    local html = getLinked(LISTINGS)
    local cash, at = findCash(html, false)
    if cash ~= nil then return result(html, cash, at, "Seite Investieren") end
    collect(html)
  end

  for i, path in ipairs(queue) do
    if i > MAX_CASH_FETCHES then break end
    local html = getLinked(path, frameOf[path])
    local cash, at = findCash(html, true)
    if cash ~= nil then return result(html, cash, at, path) end
  end

  if DEBUG then
    print("[Guthaben] gepruefte Seiten: " .. #pages .. (listingsLinked and " + Investieren" or "") ..
          ", Fragmente: " .. (#queue > 0 and table.concat(queue, ", ") or "keine"))
  end
  return {}
end

-- Gesamt-Bestandswert des Portals (Kachel "Bestandswert" der
-- Investitionsliste, sonst der Startseite) -- ohne weiteren Abruf
local function portalTotal ()
  return (amountAtLabel(listHtml, "Bestandswert")) or (amountAtLabel(homeHtml, "Bestandswert"))
end

local function ensurePortfolio ()
  if portfolio ~= nil then return portfolio end

  MM.printStatus("WIWIN: Investitionen laden")

  local rows, seen = {}, {}
  collectList("active", rows, seen)
  if INCLUDE_REPAID then collectList("finished", rows, seen) end
  dbg("Investitionen gefunden: " .. #rows)
  if #rows == 0 and DEBUG then
    local html = safeGet(INVEST_LIST) or ""
    print("[investments] " .. html:sub(1, 1500):gsub("%s+", " "))
  end

  local positions = {}
  for _, row in ipairs(rows) do
    MM.printStatus("WIWIN: Investition " .. row.id)
    local html = FETCH_DETAILS and safeGet(INVEST_LIST .. "/" .. row.id) or nil
    local inv = parseInvestment(html, row)
    if inv.amount == nil then
      print("WIWIN: Investition " .. row.id .. " (" .. tostring(inv.name) .. "): kein Wert erkannt -- uebersprungen.")
    elseif inv.amount == 0 and not INCLUDE_REPAID then
      dbg("  Investition " .. row.id .. ": 0,00 -> uebersprungen")
    else
      table.insert(positions, inv)
      dbg(string.format("  %-36s %10.2f EUR  ISIN=%s  %s  [%s]",
          tostring(inv.name), inv.amount, tostring(inv.isin), tostring(inv.contractNo), inv.source))
    end
  end

  local bal = {}
  if INCLUDE_CASH then
    bal = fetchBalance()
    dbg("Guthaben: " .. tostring(bal.cash) .. "  IBAN: " .. tostring(bal.iban))
    if bal.cash == nil then
      print("WIWIN: Guthaben des Verrechnungskontos auf den Portalseiten nicht gefunden -- " ..
            "Depot ohne Guthaben. DEBUG=true zeigt, welche Seiten geprueft wurden.")
    end
  end

  -- Plausibilitaet: Summe der Positionen gegen den Portal-Bestandswert.
  -- Nur eine Warnung -- die Positionen bleiben, wie sie gelesen wurden.
  local total = portalTotal()
  if total ~= nil then
    local sum = 0
    for _, inv in ipairs(positions) do
      if inv.listStatus ~= "finished" then sum = sum + inv.amount end
    end
    if math.abs(sum - total) > 0.01 then
      print(string.format("WIWIN: Summe der Positionen (%.2f EUR) weicht vom Bestandswert " ..
        "des Portals (%.2f EUR) ab. Moegliche Ursachen: Detailseite nicht geladen " ..
        "(Wert = Investitionsbetrag), Position nicht erkannt. DEBUG=true fuer Details.", sum, total))
    else
      dbg(string.format("Plausibilitaet OK: Positionen %.2f EUR = Portal-Bestandswert", sum))
    end
  end

  portfolio = {
    positions = positions,
    cash      = bal.cash,
    iban      = bal.iban,
    blz       = bal.blz,
    konto     = bal.konto
  }
  return portfolio
end

-- Positionsname inkl. optionaler Zusaetze
local function positionName (inv)
  local label = inv.name or ("Investition " .. tostring(inv.id))
  if inv.issuer and inv.issuer ~= "" then
    label = label .. " (" .. inv.issuer .. ")"
  end
  if RICH_NAMES then
    local extra = {}
    if inv.instrument and inv.instrument ~= "" then table.insert(extra, inv.instrument) end
    if inv.contractNo and inv.contractNo ~= "" then table.insert(extra, inv.contractNo) end
    if #extra > 0 then label = label .. " · " .. table.concat(extra, " · ") end
  end
  return label
end

-- ---------------------------------------------------------------------------
-- Einsprungspunkte
-- ---------------------------------------------------------------------------

function SupportsBank (protocol, bankCode)
  return protocol == ProtocolWebBanking and bankCode == "WIWIN Crowdinvesting"
end

function InitializeSession (protocol, bankCode, username, reserved, password)
  MM.printStatus("WIWIN: Anmeldung")
  dbg("Login-Weg: invest.wiwin.de (Portagon-Kundenportal)")
  homeHtml, listHtml, fetched, portfolio = nil, nil, {}, nil

  if type(username) ~= "string" or username == ""
     or type(password) ~= "string" or password == "" then
    print("WIWIN: E-Mail oder Passwort fehlt.")
    return LoginFailed
  end

  local loginPage = (request("GET", LOGIN_URL))
  local token = extractCsrf(loginPage)
  if token == nil then
    return "WIWIN-Anmeldeseite: kein CSRF-Token gefunden. Ist invest.wiwin.de erreichbar?"
  end
  dbg("CSRF-Token Laenge: " .. #token)

  -- Feldnamen wie der Browser URL-kodiert (session%5Bemail%5D)
  local function field (k, v)
    return MM.urlencode(k, "UTF-8") .. "=" .. MM.urlencode(v, "UTF-8")
  end
  local body = field("authenticity_token", token) ..
               "&" .. field("session[email]", username) ..
               "&" .. field("session[password]", password) ..
               "&" .. field("commit", "Anmelden")

  local result = (request("POST", LOGIN_URL, body,
                          "application/x-www-form-urlencoded; charset=UTF-8",
                          {["Origin"] = BASE, ["Referer"] = LOGIN_URL}))

  if type(result) == "string" then
    -- Zweiter Faktor (Devise-Two-Factor o.ae.): nicht unterstuetzt, klar melden
    if result:find("otp_attempt", 1, true) or result:find('name="otp"', 1, true)
       or result:find("one_time_password", 1, true) then
      return "WIWIN verlangt einen zweiten Faktor (Einmalcode). Dieser Anmeldeweg " ..
             "wird von der Extension noch nicht unterstuetzt -- bitte melden."
    end
    -- Login-Formular erneut sichtbar -> Zugangsdaten abgelehnt
    if result:find("session%[password%]") then
      local flash = flashMessage(result)
      print("WIWIN: Anmeldung abgelehnt" .. (flash and (": " .. flash) or "") ..
            ". Hinweis: Zugangsdaten von invest.wiwin.de verwenden, nicht von wiwin-invest.de.")
      return LoginFailed
    end
    -- Nach dem Login landet der Browser auf der Startseite; sie dient als
    -- Ausgangspunkt fuer verlinkte Seiten (Guthaben) und den Bestandswert.
    homeHtml = result
  end

  return nil
end

function ListAccounts (knownAccounts)
  local p = ensurePortfolio()

  local accounts = {}

  local depot = {
    name          = "WIWIN Depot",
    accountNumber = p.konto or DEPOT_NUMBER,
    portfolio     = true,
    type          = AccountTypePortfolio,
    currency      = CURRENCY
  }
  if p.blz then depot.bankCode = p.blz end
  table.insert(accounts, depot)

  if INCLUDE_CASH and SEPARATE_CASH_ACCOUNT then
    local cash = {
      name          = "WIWIN Verrechnungskonto",
      accountNumber = p.iban or CASH_NUMBER,
      portfolio     = false,
      type          = AccountTypeGiro,
      currency      = CURRENCY
    }
    if p.blz  then cash.bankCode = p.blz end
    if p.iban then cash.iban = p.iban end
    table.insert(accounts, cash)
  end

  if #p.positions == 0 and p.cash == nil then
    return "Keine Investitionen und kein Guthaben gefunden. DEBUG=true setzen und Protokoll pruefen."
  end
  return accounts
end

function RefreshAccount (account, since)
  local p = ensurePortfolio()

  -- Separates Cash-Konto
  if SEPARATE_CASH_ACCOUNT and not account.portfolio
     and (account.accountNumber == p.iban or account.accountNumber == CASH_NUMBER) then
    return {balance = (type(p.cash) == "number") and p.cash or 0, transactions = {}}
  end

  -- Depot: eine Position je Investition, mit strukturierten Feldern
  local securities = {}
  for _, inv in ipairs(p.positions) do
    local sec = {
      name     = positionName(inv),
      amount   = inv.amount,
      currency = CURRENCY
    }
    if inv.isin then sec.isin = inv.isin end
    if inv.date then sec.tradeTimestamp = inv.date end
    -- Stueckzahl/Kurs nur setzen, wenn BEIDE bekannt sind (sonst wuerde
    -- MoneyMoney einen Wert aus Kurs*Stueck berechnen, der vom Bestandswert
    -- abweichen koennte).
    if inv.quantity and inv.price then
      sec.quantity      = inv.quantity
      sec.purchasePrice = inv.price
    end
    table.insert(securities, sec)
  end

  -- Guthaben als Position im Depot (sofern nicht als eigenes Konto gefuehrt);
  -- auch negativ, damit der Depotwert dem Portal entspricht.
  if INCLUDE_CASH and not SEPARATE_CASH_ACCOUNT
     and type(p.cash) == "number" and p.cash ~= 0 then
    table.insert(securities, {
      name     = "Verfügbares Guthaben (Verrechnungskonto Baader Bank)",
      amount   = p.cash,
      currency = CURRENCY
    })
  end

  return {securities = securities}
end

function EndSession ()
  pcall(function () request("GET", BASE .. "/investor/logout") end)
  if connection ~= nil then
    pcall(function () connection:close() end)
    connection = nil
  end
  portfolio, homeHtml, listHtml, fetched = nil, nil, nil, {}
  return nil
end

dbg("WIWIN Extension geladen (v1.06)")
