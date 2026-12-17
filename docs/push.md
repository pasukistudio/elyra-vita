# Push-Mitteilungen (Haushaltspunkte)

Hakt jemand im Haushalt eine Aufgabe mit Punkten ab, bekommen die anderen
Mitglieder „Anna hat Wäsche gemacht (+3)“. Mehrere Haken kurz hintereinander
werden eine Mitteilung. Außerdem verschwinden auf allen Geräten des Haushalts
die Erinnerungen an das, was schon erledigt ist.

## Ablauf

1. `complete_task()` legt die Erledigung an; ein Auslöser schreibt sie in die
   Warteschlange `private.push_outbox`. Ausgelassene Runden nicht.
2. pg_cron ruft jede Minute `private.push_dispatch()`. Ist nichts fertig, geht
   keine Anfrage hinaus. Fertig ist eine Gruppe (Haushalt + Person), wenn ihr
   letzter Haken 2 Minuten alt ist, spätestens 10 Minuten nach dem ersten.
   Gruppen, die älter als eine Stunde sind, werden verworfen.
3. `push_dispatch()` ruft über pg_net die Edge Function `push-dispatch` mit dem
   Kopf `x-dispatch-secret`. Adresse und Geheimnis stehen im Vault.
4. Die Funktion holt mit `push_claim()` die fertigen Gruppen ab. Abholen und
   „gesendet“ markieren geschieht in einem Schritt: Jede Erledigung wird
   höchstens einmal gemeldet. In der Wartezeit Zurückgenommenes fällt weg.
5. Je Gerät der Mitglieder: Wer nicht selbst abgehakt hat und die Einstellung
   anhat, bekommt die sichtbare Mitteilung. Alle anderen Geräte (die eigenen,
   abgeschaltete) bekommen nur einen Hintergrund-Push.
6. Die App entfernt die Erinnerungen `chore-<Aufgabe>-<Tag>`, gleicht ab und
   plant neu. Antippen öffnet Planen > Aufgaben.
7. Antwortet Apple, dass eine Kennung ungültig ist, entfernt
   `push_forget_tokens()` sie.

Geräte-Kennungen (`push_devices`) schreibt die App nur über
`register_push_device()` (angemeldet, mit Haushalt) und `forget_push_device()`
(beim Abmelden; geht auch ohne Anmeldung, die Kennung selbst ist der Nachweis).
Mit dem Konto werden seine Kennungen gelöscht. Wer einen Haushalt verlässt,
bekommt sofort nichts mehr: Die Empfänger werden erst beim Senden bestimmt.
Geräte, die sich 90 Tage nicht gemeldet haben, fallen weg (die App meldet sich
täglich).

## Grenzen

- Hintergrund-Pushes stellt iOS gedrosselt zu, bei wenig Akku verzögert, und
  gar nicht, wenn die App im App-Umschalter weggewischt wurde. Dann kommt die
  lokale Erinnerung wie bisher. Das Zurückziehen ist eine Verbesserung, keine
  Zusage.
- Höchstens einmal statt mindestens einmal: Fällt die Funktion nach dem
  Abholen aus, fehlt diese eine Mitteilung.
- Abgemeldet ohne Netz: Bis die App wieder online ist, können noch
  Mitteilungen des alten Kontos kommen.
- Die Uhr braucht nichts Eigenes: iOS zeigt die Mitteilungen dort, wenn das
  iPhone gesperrt ist.

## Einmal einrichten (Kontoinhaber)

Schlüssel und Geheimnisse gehören nicht ins Repo und in keine Nachricht.

1. **Apple-Schlüssel:** Apple Developer > Certificates, Identifiers & Profiles
   > Keys > „+“: Name z. B. „Elyra Vita Push“, „Apple Push Notifications
   service (APNs)“ anhaken, Umgebung „Sandbox & Production“, anlegen und die
   `.p8`-Datei laden (geht nur einmal). Key ID notieren; die Team ID steht
   oben rechts unter dem Namen.
2. **App-ID:** Identifiers > `de.pasukistudio.elyra-vita` > Capability „Push
   Notifications“ anhaken und speichern. Danach in Xcode einmal mit
   automatischer Signierung bauen (oder die Profile neu laden), damit die
   Profile die Fähigkeit enthalten. Die App trägt `aps-environment` schon in
   den Entitlements; beim Hochladen nach App Store Connect setzt Xcode es auf
   `production`.
3. **Migration** `20261222100000_push_notifications.sql` im SQL-Editor
   ausführen. Sie schaltet pg_net ein (Database > Extensions, falls das im
   SQL-Editor nicht erlaubt ist) und plant den Auftrag `push-dispatch` in
   pg_cron.
4. **Geheimnis erzeugen**, z. B. im Terminal `openssl rand -hex 32`.
5. **Vault** (SQL-Editor), mit der eigenen Projekt-Adresse und dem Geheimnis:

   ```sql
   select vault.create_secret('https://<projekt>.supabase.co', 'push_project_url');
   select vault.create_secret('<geheimnis>', 'push_dispatch_secret');
   ```

6. **Function-Secrets** (Edge Functions > Secrets):

   | Name | Inhalt |
   | --- | --- |
   | `APNS_TEAM_ID` | Team ID |
   | `APNS_KEY_ID` | Key ID aus Schritt 1 |
   | `APNS_PRIVATE_KEY` | ganzer Inhalt der `.p8`-Datei |
   | `PUSH_DISPATCH_SECRET` | dasselbe Geheimnis wie im Vault |
   | `APNS_TOPIC` | optional, Standard `de.pasukistudio.elyra-vita` |

   `SUPABASE_URL` und den geheimen API-Schlüssel (`SUPABASE_SECRET_KEYS`,
   sonst `SUPABASE_SERVICE_ROLE_KEY`) setzt Supabase selbst.
7. **Funktion** `push-dispatch` mit `index.ts`, `handler.ts`, `apns.ts` und
   `message.ts` anlegen (Dashboard oder `supabase functions deploy
   push-dispatch --no-verify-jwt`). „Verify JWT“ ausschalten: Die Funktion
   prüft den Kopf `x-dispatch-secret` selbst.

## Prüfen

- Lokal: `sh supabase/checks/lokal/pruefen.sh` (Datenbank, pg_cron, pg_net und
  Vault nachgebaut) und `deno test --no-remote supabase/functions/push-dispatch/`
  (ohne Apple, ohne Netz).
- Echt: Zwei Konten im selben Haushalt auf zwei iPhones. Auf dem einen
  abhaken; nach 2 bis 3 Minuten erscheint die Mitteilung auf dem anderen.
  Database > Cron > `push-dispatch` zeigt die Läufe, Edge Functions > Logs die
  Antworten von Apple (`sent`, `failed`, `removed`), ohne Kennungen und Texte.
  Ein Build aus Xcode nutzt Apples Testserver, TestFlight den echten.

## Datenschutz

- Neu gespeichert wird je Gerät die Push-Kennung von Apple, verknüpft mit dem
  Konto, dazu Umgebung, die Einstellung und Zeitpunkte. Zweck: Mitteilungen an
  die eigenen Geräte. Gelöscht beim Abmelden, mit dem Konto und nach 90 Tagen
  ohne Meldung.
- Inhalt der Mitteilungen (Name aus dem Profil, Aufgabe, Punkte, Name der
  Liste) geht über Apples Push-Dienst an die Geräte der anderen Mitglieder
  desselben Haushalts. Die Warteschlange hält nur Verweise und wird nach einem
  Tag geleert.
- `PrivacyInfo.xcprivacy` nennt dafür „Device ID“ (verknüpft, kein Tracking,
  App-Funktion). In App Store Connect bei den Datenschutzangaben ebenso
  „Gerätekennung“ ergänzen.
- Für die Datenschutzerklärung (Website), Baustein: „Wenn du einem Haushalt
  angehörst, speichern wir die Push-Kennung deines Geräts, um dir Mitteilungen
  zu senden, wenn jemand im Haushalt eine Aufgabe erledigt. Die Mitteilung
  enthält Namen, Aufgabe und Punkte und wird über den Apple Push Notification
  Service zugestellt. Du kannst sie in der App abschalten; beim Abmelden und
  mit dem Konto wird die Kennung gelöscht.“
