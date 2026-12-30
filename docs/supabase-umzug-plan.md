# Umzug von iCloud zu Supabase

Entwurf vom 01.12.2026, Stand nachgezogen am 12.12.2026. iCloud ist im Zweig
`feature/supabase` entfernt.

**Stand:** Schritte 0 bis 8 sind erledigt. Anmeldung mit Apple, Abgleich der
Einkaufs- und To-do-Listen, Haushalt, Einladung und Teilen (Schritte 9 bis 11)
sind gebaut, aber nur im Debug-Build. Offen: E-Mail-Code, die Stufen 2 bis 4
(Schritt 12) und alles vor der Veröffentlichung (Schritt 13).

## Ziel

Elyra Vita bekommt eine gemeinsame Datenbasis, die später auch eine
Android-App nutzen kann. SwiftData bleibt die lokale Datenbank, die App
funktioniert weiter ohne Netz und ohne Konto.

## Von Elyra Budget übernehmen

- Eigener Abgleich zwischen SwiftData und Supabase.
- Region Frankfurt, Zugriffsregeln in der Datenbank (RLS), nur der
  veröffentlichbare Schlüssel in der App.
- Anmeldung mit Apple oder E-Mail-Code.
- Haushalt mit Mitgliedern und Einladungscode.
- IDs aus der App bleiben, Serverzeit entscheidet, Löschmarkierungen mit
  Leeren nach 30 Tagen.
- Prüfskripte für die Zugriffsregeln.

In Budget steckt das bisher nur im Debug-Build. Der Abgleich hat dort rund
1.750 Zeilen und ist auf die Budget-Tabellen zugeschnitten. Für den Anfang
wird er kopiert und angepasst; ein gemeinsames Paket lohnt sich erst, wenn
beide Apps stabil laufen.

## Entscheidungen (01.12.2026)

1. **Leer anfangen:** iCloud kommt ganz raus, bisherige Einträge werden nicht
   übernommen. Eine Sicherung vom iPhone liegt auf dem Mac. Eine ältere,
   unabhängige Version bei einer zweiten Person bleibt vorerst außen vor.
2. **Eigenes Supabase-Projekt** für Vita, getrennt von Budget. Folge: eigenes
   Konto je App und möglicherweise zusätzliche Kosten (im Dashboard prüfen).
3. **Gesundheitswerte erst später** hochladen, siehe Stufe 4.
4. **Teilen über den Haushalt:** ausgewählte Listen und Rezeptbücher liegen im
   Haushalt. Kein „Nur ansehen“ je Liste, Mitglieder dürfen bearbeiten.

## Daten

| Gruppe | Modelle | Teilbar | Stufe |
|---|---|---|---|
| Planung | ShoppingList, ShoppingListItem, ShoppingListItemHistory, TodoList, TodoTask | ja | 1 |
| Rezepte | Recipe, RecipeIngredient, RecipeStep, RecipeBook, RecipeBookMembership | ja | 2 |
| Gewohnheiten | Habit, HabitCompletion | nein | 3 |
| Einstellungen | UserSettings (Name, Darstellung, Ziele) | nein | 3 |
| Ernährung und Körper | NutritionEntry, CustomFood, FavoriteFood, WaterEntry, WeightEntry | nein | 4 |

`Household` und `SharedResourceGrant` werden durch Haushalt und Mitglieder vom
Server ersetzt.

### Gesundheitsdaten

- Werte aus HealthKit werden heute nur gelesen und nicht gespeichert. Das
  bleibt so, sie werden nie hochgeladen.
- Gewicht, Ernährung und Wasser sind eigene Eingaben, aber trotzdem
  Gesundheitsdaten (Art. 9 DSGVO). Vor Stufe 4 braucht es eine ausdrückliche
  Einwilligung, eine angepasste Datenschutzerklärung und einen Blick in die
  App-Store-Regeln zu Gesundheitsdaten. Rechtlich prüfen lassen.

## Teilen

Technisch: Jeder Datensatz hat `owner_id` und `household_id` (leer = persönlich).
Beides ändert sich nach dem Anlegen nie (ein Trigger verbietet es). Eine Liste
zu teilen bedeutet deshalb: Kopie im Haushalt anlegen, persönliche Liste als
gelöscht markieren; das macht später eine Funktion auf dem Server (Schritt 11).
Kinder (Artikel, Aufgaben) müssen im selben Bereich liegen wie ihre Liste.
Der Änderungszähler läuft je Bereich (Haushalt-ID oder Konto-ID), abgefragt mit
`scope_seq(bereich)`.

Jeder Datensatz gehört auf dem Server zu einem Bereich: „Persönlich“ (nur die
Person selbst) oder ein Haushalt. Eine Liste teilen heißt, sie in den Haushalt
zu verschieben. Alles andere bleibt privat. So lassen sich Zugriffsregeln und
Änderungszähler aus Budget weitgehend übernehmen, und es gibt keinen zweiten,
gespiegelten Datenbestand wie in der CloudKit-Lösung.

## Vorarbeiten in der App

1. **IDs ergänzen:** `NutritionEntry`, `WaterEntry`, `WeightEntry` und
   `UserSettings` haben keine eigene ID. Da leer angefangen wird, ist keine
   Übernahme alter Datensätze nötig.
2. **Geprüft, keine Änderung nötig:** `CustomFood.id` ist eine UUID als Text.
   `FavoriteFood.id` ist die ID des Lebensmittels (`custom-<UUID>`,
   `off-<Barcode>` oder ein fester Name der eingebauten Lebensmittel) und
   damit auf jedem Gerät gleich. Auf dem Server gilt sie je Haushalt als
   Schlüssel: Derselbe Favorit auf zwei Geräten wird zu einer Zeile. Ein Test
   sichert das ab.
3. **Erledigt:** iCloud-Spiegelung, Berechtigungen und Anzeige entfernt. Das
   CloudKit-Teilen liegt nur noch im Zweig `feature/icloud-household-sharing`.

Vor der ersten Installation der neuen Version auf einem iPhone mit alter
Version: App dort löschen (selbst), damit wirklich leer begonnen wird. Bis
Supabase läuft, gibt es keinen Abgleich und keine Kopie durch die App.

## Schritte

Jeder Schritt endet mit etwas, das sich ausprobieren lässt. Die Nummern F und C
stammen aus einem Testbericht vom 01.12.2026. Erst die Fehler, dann der
Umzug: Sonst wandern falsche Werte auf den Server.

0. **Erledigt:** eigene Daten vom iPhone gesichert (Wiederherstellung nicht
   erprobt).
1. **Erledigt:** Zweig `feature/supabase` ab `78a7eaa`, ohne iCloud.
2. **Falsche Daten verhindern:** F1, F2, C1, C8, F8, C5 erledigt.
3. **Gewohnheiten und Listen:** erledigt (F5, F6, C2, C3, F11, C4).
4. **Suche und Import:** erledigt (F4, F3, F7, C6; dazu C7).
5. **Oberfläche:** F9, F10, Gewichtskarte, Scan-Knopf, Aufgaben und Rezeptseite
   erledigt, App-Icon liegt vor, die unerreichbare Seite „Fortschritt“ ist
   entfernt.
6. **Vorarbeiten 1 und 2** (IDs) erledigt.
7. **Erledigt:** Projekt `elyra-vita` (Kennung `mvzpwfnyajhmfdiyzlrm`, Free-Plan,
   Region Europa) angelegt, Passwort beim Besitzer.
8. **Erledigt:** Schema und Zugriffsregeln für Stufe 1 liegen in
   `supabase/migrations/` und sind im Projekt eingespielt (beide Dateien, in
   dieser Reihenfolge). `supabase/checks/check-stage1.sql` prüft mit
   erfundenen Nutzern; der Block endet immer mit einer Ausnahme, es bleibt
   nichts gespeichert. Nachgeschärft mit `20261210100000_harden_stage1.sql`
   (Issue #43, am 10.12.2026 eingespielt): siehe
   „Server nachgeschärft“.
9. Anmeldung und Konto-Seite in der App.
10. Abgleich für Listen, zuerst mit einem, dann mit zwei Geräten.
11. Haushalt und Einladung.
12. Stufen 2 und 3, danach Stufe 4 nach der Datenschutzprüfung.
13. Vor der Veröffentlichung: Konto löschen in der App, Apple-Anmeldung
    widerrufen, eigener Mailversand, Auftragsverarbeitungsvertrag, Backups,
    App-Datenschutzangaben, README.

## Abgleich (Stufe 1, 10.12.2026)

Gebaut unter `Elyra_Vita/Shared/Services/Backend/Sync`, nur im Debug-Build,
Start über *Einstellungen > Konto > Jetzt abgleichen*. Angelehnt an den Abgleich
in Elyra Budget, aber ohne Belege, Bereiche und Haushalte (kommen mit #33).

- SwiftData bleibt die lokale Datenbank, Löschen bleibt lokal hart.
- Je Zeile merkt sich das Gerät einen Fingerabdruck des zuletzt abgeglichenen
  Inhalts (`SyncState`, eine Datei je Konto). Weicht er ab oder fehlt er:
  hochladen. Bekannt, aber lokal weg: auf dem Server als gelöscht markieren.
- Erst herunterladen (Zeilen mit `change_seq` über dem gemerkten Stand, bis zum
  Stand von `scope_seq`), dann hochladen, Listen vor ihren Einträgen.
- Eine hier geänderte, noch nicht hochgeladene Zeile wird beim Herunterladen
  nicht überschrieben und danach hochgeladen: pro Zeile gewinnt die zuletzt
  eingetroffene ganze Zeile. Auf dem Server Gelöschtes bleibt gelöscht.
- Schutz: Sollen mehr als 20 und mehr als die Hälfte der bekannten Einträge auf
  dem Server gelöscht werden, hält der Abgleich an (zum Beispiel nach einem
  zurückgesetzten lokalen Speicher). Einträge, die mit ihrer Liste weggehen,
  zählen nicht mit. In den Einstellungen lässt sich der Abgleich dann mit
  „Trotzdem abgleichen“ bestätigen.
- Kontowechsel: Gehören die lokalen Daten einem anderen Konto, bleiben sie hier
  liegen und gehen nicht ins neue Konto (`SyncState.ignored`). Beim Abmelden
  fragt die App, ob die Listen auf dem Gerät bleiben oder gelöscht werden.
  Wem was gehört, hält `SyncOwnership` beim Abmelden fest. „Löschen“ entfernt nur
  das eigene, nie das eines anderen Kontos. Fehlt nach einem Kontowechsel etwas
  auf dem Gerät, kommt es vom Server zurück, statt dort gelöscht zu werden.
- Einträge, deren Liste lokal fehlt, bleiben lokal und blockieren nichts.
- Jeder Schritt darf wiederholt werden. Beim Herunterladen werden die
  Fingerabdrücke nach jeder empfangenen Tabelle gesichert, der Zählerstand erst
  am Ende; beim Hochladen nach jedem Stapel. (Früher stand hier „nach jeder
  Tabelle“, das stimmte beim Herunterladen nicht.)
- Getestet gegen einen nachgebildeten Server mit zwei Geräten
  (`SyncEngineTests`, mit Bereichen und Besitzern). Erster Lauf gegen die echte Datenbank am
  10.12.2026 vom iPhone: 1 Einkaufsliste, 4 Artikel, 6 gemerkte Namen, 1 To-do-
  Liste und 1 Aufgabe kamen an. Ändern, Löschen und ein zweites Gerät sind gegen
  die echte Datenbank noch nicht geprüft (Issue #32).

## Server nachgeschärft (Issue #43, 10.12.2026)

Migration `20261210100000_harden_stage1.sql`, geprüft mit 80 Punkten in
`check-stage1.sql` gegen ein lokales Postgres 17 mit nachgebauten
Supabase-Teilen (auth, Rollen, Standardrechte). Am 10.12.2026 eingespielt und
auf dem Projekt erneut geprüft.

- **Anlegen durch Mitglieder:** Ein Mitglied darf Artikel in gemeinsamen Listen
  anderer Mitglieder anlegen. Die Bereichsprüfung vergleicht im Haushalt nur
  noch die `household_id`; persönliche Zeilen müssen dem Besitzer der Liste
  gehören. Der Besitzer einer Zeile bleibt unveränderlich.
- **Besitzerrolle:** Je Haushalt genau ein Besitzer (eindeutiger Index). Rollen
  ändern nur Funktionen, nie Clients: `transfer_household_ownership(haushalt,
  neuer_besitzer)`.
- **Konto löschen:** Ein Auslöser auf `auth.users` gibt vorher die Besitzerrolle
  an das dienstälteste Mitglied weiter (oder löst einen Haushalt ohne weitere
  Mitglieder auf) und überträgt gemeinsame Zeilen der Person an den Besitzer.
  Das ist eine normale Änderung mit neuer Nummer, andere Geräte laden sie beim
  Abgleich. Persönliche Zeilen entfallen mit dem Konto; eine Löschmarkierung
  sähe niemand. Wird ein Haushalt gelöscht, verlieren alle Mitglieder zugleich
  den Zugriff: Die App muss lokale Kopien dann selbst aufräumen.
- **Einladungen:** `create_invitation(haushalt)` erzeugt den Code auf dem Server
  (32 Zeichen, 122 Zufallsbits), speichert nur den Hash und setzt den Ablauf auf
  7 Tage; höchstens 10 offene je Haushalt. Direktes Anlegen und Ändern von
  Einladungen ist gesperrt. **Geändert:** `accept_invitation(code)` gibt bei
  falschem oder abgelaufenem Code `null` zurück statt einer Ausnahme (eine
  Ausnahme würde den Fehlversuchszähler zurückrollen). Nach 5 Fehlversuchen in
  15 Minuten sperrt der Server das Konto 15 Minuten (`too many failed attempts`).
- **Rechte:** Zuerst alles entziehen (`revoke all`), dann gezielt vergeben;
  Zugriffsregeln je Befehl. Es gibt kein delete-Recht auf Planungsdaten.

## Home Assistant (Issue #155, 12.12.2026)

Zugang für Home Assistant zu genau einer Einkaufsliste über einen widerrufbaren
Token: Migration `20261212100000_home_assistant_access.sql`, Vertrag und
Einrichtung in [home-assistant.md](home-assistant.md). Lokal geprüft
(`sh supabase/checks/lokal/pruefen.sh`), inzwischen im Projekt eingespielt.

## Rezepte (Issue #26, Stufe 2, 18.12.2026)

Rezepte, Rezeptbücher und Bucheinträge gleichen ab, sobald der Server die
Migration `20261224100000_recipes.sql` kennt; Rezeptbücher lassen sich mit
`20261225100000_share_recipe_book.sql` im Haushalt teilen. Zutaten und Schritte
stehen als JSON im Rezept, eigene Fotos gibt es nicht (nur die Bild-Adresse).
Beim ersten Abgleich je Gerät werden gleiche Rezepte eins. Einzelheiten,
Entwürfe für Datenschutzerklärung, Nutzungsbedingungen und
App-Datenschutzangaben sowie die Reihenfolge beim Einspielen:
[rezepte.md](rezepte.md). Beide Migrationen sind lokal geprüft, aber noch nicht
im Projekt eingespielt.

## Gestaltung

Die App darf grundlegend überarbeitet werden, auch das Design. Elyra Budget
kann als Vorbild dienen, muss aber nicht. Noch offen: Vorschlag erstellen,
bevor die Oberfläche (Schritt 5) angefasst wird.

Stand: Ein Entwurf liegt im Zweig `feature/design-test` (Heute, Ernährung,
Einkauf, Rezepte). Hausfarbe ist Türkis; die Voreinstellung „Blau“ der Profile
steht dafür. Noch offen: Haushalt-Seite, Gewichtskarte, Feinschliff der
Detailseiten.

## Zu beachten

- Pro Datensatz gewinnt die zuletzt eingetroffene ganze Zeile. Ändern zwei
  Personen offline denselben Eintrag, geht eine Änderung verloren.
- Der Abgleich aus Budget liest jedes Mal alle Daten. Ernährungseinträge
  wachsen täglich; vor Stufe 4 die Geschwindigkeit messen.
- Supabase löst nur die Datenseite. Die SwiftUI-Oberfläche läuft nicht auf
  Android; womit die Android-App gebaut wird, ist eine eigene Entscheidung.
