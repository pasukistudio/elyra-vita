# Home Assistant: Zugang zur Einkaufsliste

Stand: 12.12.2026, Issue #155. Nur die Serverseite; die Integration in Home
Assistant folgt später. Migration:
`supabase/migrations/20261212100000_home_assistant_access.sql`, geprüft mit
`supabase/checks/check-homeassistant.sql`.

Ziel: Home Assistant führt eine Einkaufsliste der App als todo-Entität. Ein
Sprachbefehl wie „Füge Bananen zur Einkaufsliste hinzu“ landet als normaler
Artikel in der Liste und kommt beim nächsten Abgleich in der App an.

## Sicherheitsmodell

- **Ein Token je Liste.** Home Assistant bekommt weder ein Passwort noch den
  Servicekonto-Schlüssel, sondern einen Token der Form `evha_` + 64 Hex-Zeichen
  (244 Zufallsbits, auf dem Server erzeugt). Gespeichert wird nur der
  SHA-256-Hash (`private.ha_tokens`). Wer die Datenbank liest, kann damit
  nichts anfangen.
- **Im Namen der ausstellenden Person.** Neue Zeilen gehören ihr
  (`owner_id`), gemeinsame Listen liegen weiter im Haushalt.
- **Bei jedem Aufruf neu geprüft:** nicht widerrufen, Liste nicht gelöscht,
  die Person besitzt die persönliche Liste noch bzw. ist noch Mitglied des
  Haushalts. Sonst `401 invalid token`, immer mit derselben Meldung.
- **Nur diese Liste.** Die vier Funktionen lesen und schreiben ausschließlich
  Artikel der Liste, an die der Token gebunden ist. Andere Tabellen, Listen,
  Haushalte oder Konten sind nicht erreichbar.
- **Begrenzt:** Name höchstens 200 Zeichen, Notiz 1000, keine Steuerzeichen,
  höchstens 300 Artikel je Liste beim Hinzufügen, 100 IDs je Löschaufruf,
  500 Artikel beim Lesen, 60 Aufrufe je Minute und Token, 10 nicht
  widerrufene Tokens je Person.
- **Keine Token in Adressen und Meldungen.** Die Funktionen sind `volatile`,
  PostgREST nimmt sie deshalb nur per POST an: Der Token steht im Rumpf, nicht
  in der URL (die in Zugriffsprotokollen landet). Fehlermeldungen enthalten ihn
  nie.

### Warum Datenbankfunktionen statt Edge Function

Erwogen war eine Edge Function, die den Token prüft und dann mit dem
Servicekonto-Schlüssel schreibt. Gewählt sind stattdessen Funktionen in der
Datenbank (`security definer`), die Home Assistant mit dem öffentlichen
Schlüssel aufruft:

- Kein Servicekonto-Schlüssel im Spiel, auch nicht in einer Funktion. Eine
  Lücke in einer Edge Function hätte Zugriff auf alle Tabellen; hier kann jede
  Funktion nur das, was in ihr steht.
- Prüfung und Schreiben laufen in einer Transaktion mit denselben Auslösern
  wie die App (Zähler, Serverzeit, Bereichsprüfung, Löschmarkierung).
- Lokal vollständig prüfbar (nur Postgres), nichts zu deployen außer einer
  Migration.
- Der öffentliche Schlüssel steckt ohnehin in der App; er allein erlaubt mit
  diesen Funktionen nichts ohne gültigen Token. Erraten ist bei 244 Bits
  aussichtslos, deshalb gibt es keine Sperre für falsche Tokens.

Nachteil: Home Assistant braucht neben dem Token die Projekt-URL und den
öffentlichen Schlüssel. Die Adresse ist die von PostgREST (`/rest/v1/rpc/…`).

## Einrichten (am echten Projekt, selbst ausführen)

Voraussetzung: Die Migrationen davor sind eingespielt, insbesondere
`20261210100000_harden_stage1.sql` und `20261211100000_share_lists.sql`.

1. **Migration einspielen:** Inhalt von
   `supabase/migrations/20261212100000_home_assistant_access.sql` im
   SQL-Editor ausführen.
2. **Prüfen (optional):** Inhalt von `supabase/checks/check-homeassistant.sql`
   ausführen. Erwartet: Fehler mit `ERGEBNIS fehlgeschlagen=0`. Es bleibt
   nichts gespeichert.
3. **Listen-ID heraussuchen** (E-Mail einsetzen):

   ```sql
   select l.id, l.name, l.household_id is not null as gemeinsam
   from public.shopping_lists l, auth.users u
   where u.email = 'DEINE-E-MAIL'
     and l.deleted_at is null
     and (l.owner_id = u.id and l.household_id is null
          or l.household_id in (select household_id from public.household_members
                                where user_id = u.id));
   ```

4. **Token ausstellen:**

   ```sql
   select private.issue_ha_token(
       (select id from auth.users where email = 'DEINE-E-MAIL'),
       'LISTEN-ID',
       'Home Assistant');
   ```

   Das Ergebnis ist der Token. Er wird nur dieses eine Mal angezeigt. Direkt in
   Home Assistant eintragen; nicht im Chat, in Notizen oder im Repository
   ablegen. Der SQL-Editor speichert die Abfrage, nicht ihr Ergebnis.
5. **In Home Assistant** (sobald die Integration existiert): Projekt-URL,
   öffentlicher Schlüssel (`sb_publishable_…` bzw. der anon-Schlüssel) und
   Token eintragen.

Später kann die App das selbst: `create_ha_token(target_list, token_label)`
(angemeldet) gibt den Token zurück, `list_ha_tokens()` zeigt die eigenen
Tokens ohne Hash.

## Widerrufen

- Im SQL-Editor, alle Tokens einer Person ansehen:

  ```sql
  select t.id, t.label, l.name as liste, t.created_at, t.last_used_at, t.revoked_at
  from private.ha_tokens t join public.shopping_lists l on l.id = t.list_id
  where t.user_id = (select id from auth.users where email = 'DEINE-E-MAIL');
  ```

- Einen widerrufen: `update private.ha_tokens set revoked_at = now() where id = 'TOKEN-ID';`
- Alle einer Person widerrufen: dieselbe Abfrage mit
  `where user_id = (select id from auth.users where email = 'DEINE-E-MAIL')`.
- Aus der App (später): `revoke_ha_token(token_id)`, nur eigene Tokens.
- Ohne Zutun ungültig: Liste gelöscht oder geteilt (die persönliche Liste ist
  danach gelöscht, für die Kopie im Haushalt braucht es einen neuen Token),
  Austritt oder Entfernen aus dem Haushalt, Konto gelöscht (Tokens werden
  mitgelöscht).

## API-Vertrag

Alle Aufrufe:

```
POST {PROJEKT-URL}/rest/v1/rpc/<funktion>
apikey: <öffentlicher Schlüssel>
Content-Type: application/json

{"token": "evha_…", …}
```

Kein `Authorization`-Kopf nötig (Rolle `anon`). GET wird abgelehnt.

### `ha_shopping_list` – Liste lesen

Rumpf: `{"token": "…"}`

```json
{
  "list": {"id": "uuid", "name": "Einkauf", "is_archived": false,
           "shared": true, "updated_at": "…"},
  "items": [
    {"id": "uuid", "name": "Bananen", "note": "", "quantity": 2, "unit": "Stück",
     "category": "", "is_completed": false, "completed_at": null,
     "sort_order": 0, "created_at": "…", "updated_at": "…"}
  ]
}
```

Nicht gelöschte Artikel, offene zuerst, dann nach `sort_order` und
`created_at`; höchstens 500. `category` leer heißt: die App erkennt die
Abteilung selbst.

### `ha_shopping_add` – Artikel hinzufügen

Rumpf: `{"token": "…", "item_name": "Bananen", "item_note": ""}` (`item_note`
optional).

Antwort: der Artikel wie oben, dazu `"merged": true|false`. Verhalten wie in
der App (`ShoppingListEditing.add`): Steht derselbe Artikel schon offen mit der
Einheit „Stück“ auf der Liste (Vergleich ohne Groß-/Kleinschreibung, Umlaute,
Zahlen und Satzzeichen), erhöht sich die Menge um 1 und es entsteht kein neuer
Eintrag. Sonst neuer Artikel mit Menge 1 „Stück“ am Ende der Liste. Der Name
wird für Vorschläge gemerkt (`shopping_list_history`). Leerraum wird
zusammengefasst, Zeilenumbrüche werden Leerzeichen.

### `ha_shopping_update` – umbenennen, Notiz, abhaken

Rumpf: `{"token": "…", "item_id": "uuid", "item_name": "…", "item_note": "…",
"completed": true}`. Alles außer `token` und `item_id` ist optional; fehlende
Felder bleiben unverändert, `"item_note": ""` leert die Notiz.

Abhaken setzt `completed_at` auf jetzt, Zurücknehmen leert es (wie in der
App). Antwort: der Artikel.

### `ha_shopping_remove` – Artikel löschen

Rumpf: `{"token": "…", "item_ids": ["uuid", …]}` (1 bis 100).

Setzt `deleted_at` (Löschmarkierung). Unbekannte, fremde oder schon gelöschte
IDs werden übergangen. Antwort: `{"removed": ["uuid", …]}`.

### Fehler

PostgREST antwortet mit `{"code": "…", "message": "…", "details": null,
"hint": null}`.

| Status | Code | Meldung | Bedeutung |
|---|---|---|---|
| 400 | PT400 | `text required`, `text too long`, `invalid characters`, `nothing to change`, `too many items`, `between 1 and 100 ids required` | Eingabe abgelehnt |
| 401 | PT401 | `invalid token` | Token falsch, widerrufen, Liste gelöscht oder kein Zugriff mehr: neu einrichten |
| 404 | PT404 | `item not found` | Artikel nicht (mehr) in dieser Liste: neu laden |
| 429 | PT429 | `rate limit exceeded` | mehr als 60 Aufrufe in der laufenden Minute |

## Was die App davon sieht

Geschrieben wird über die normalen Auslöser (`stamp_change`,
`touch_updated_at`, `same_scope`). Für den Abgleich der App
(`Elyra_Vita/Shared/Services/Backend/Sync`) sind Änderungen aus Home Assistant
deshalb dasselbe wie Änderungen von einem anderen Gerät:

- Jede Änderung bekommt eine neue `change_seq` im Bereich der Liste (Konto oder
  Haushalt) und erscheint beim nächsten Herunterladen (`rows(… after:upTo:)`).
- Gelöscht wird nur über `deleted_at`; die App entfernt solche Zeilen lokal
  (`receive`, `isDeleted`).
- Pro Zeile gewinnt die zuletzt eingetroffene ganze Zeile: Ändern Home Assistant
  und ein Gerät ohne Netz denselben Artikel, überschreibt das Gerät beim
  Hochladen die Änderung aus Home Assistant.
- `created_at` und `completed_at` werden auf Millisekunden gekürzt, wie die App
  sie schreibt.
- Erledigte Artikel entfernt die App am Folgetag selbst
  (`ShoppingListItem.shouldBeRemoved`) und markiert sie beim Abgleich als
  gelöscht. In Home Assistant verschwinden sie danach beim nächsten Lesen.
- Sortieren aus Home Assistant (todo „move“) gibt es nicht; die App ordnet nach
  `sort_order`, neue Artikel kommen ans Ende.

## Lokal prüfen

```
sh supabase/checks/lokal/pruefen.sh
```

Legt ein leeres Postgres in einem Temp-Ordner an, baut die nötigen
Supabase-Teile nach (`supabase/checks/lokal/supabase-nachbau.sql`), spielt alle
Migrationen ein und führt alle `check-*.sql` aus. Braucht nur Postgres
(Homebrew `postgresql@17`), kein Docker, kein Konto. PostgREST selbst (HTTP,
Statuscodes, POST-Zwang) ist damit nicht geprüft.
