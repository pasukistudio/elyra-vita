# Push-Mitteilungen

Zwei Arten: erledigte Aufgaben mit Punkten (gleich hier) und
[Neues auf der Einkaufsliste](#neues-auf-der-einkaufsliste). Beide nutzen
dieselben Geräte-Kennungen, denselben Cron-Auftrag und dieselbe Edge Function.

## Haushaltspunkte

Hakt jemand im Haushalt eine Aufgabe mit Punkten ab, bekommen die anderen
Mitglieder „Anna hat Wäsche gemacht (+3)“. Mehrere Haken kurz hintereinander
werden eine Mitteilung. Außerdem verschwinden auf allen Geräten des Haushalts
die Erinnerungen an das, was schon erledigt ist.

### Ablauf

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
   plant neu. Antippen öffnet den Tab Aufgaben.
7. Antwortet Apple, dass eine Kennung ungültig ist, entfernt
   `push_forget_tokens()` sie.

Geräte-Kennungen (`push_devices`) schreibt die App nur über
`register_push_device()` (angemeldet, mit Haushalt) und `forget_push_device()`
(beim Abmelden; geht auch ohne Anmeldung, die Kennung selbst ist der Nachweis).
Mit dem Konto werden seine Kennungen gelöscht. Wer einen Haushalt verlässt,
bekommt sofort nichts mehr: Die Empfänger werden erst beim Senden bestimmt.
Geräte, die sich 90 Tage nicht gemeldet haben, fallen weg (die App meldet sich
täglich).

## Neues auf der Einkaufsliste

Setzt jemand etwas auf eine geteilte Einkaufsliste, bekommen die anderen
Mitglieder eine gebündelte Mitteilung „Anna hat etwas auf die Einkaufsliste
gesetzt.“, auch wenn ihre App beendet ist (sichtbare Pushes zeigt iOS selbst).
Nie genannt werden Artikel, Anzahl und Liste.

- **Was zählt:** nur neue, offene Einträge in Haushaltslisten, auch beim
  Teilen einer Liste (eine Mitteilung für alles). Nicht: Abhaken, Umbenennen,
  Sortieren, Menge erhöhen.
- **Wer genannt wird:** wer den Eintrag angelegt hat (`owner_id`; der Server
  lässt nur den eigenen Namen zu). Über Home Assistant ist das die Person, die
  den Zugang ausgestellt hat, egal wer dort spricht oder tippt. Diese Person
  bekommt dann auch keine Mitteilung.
- **Wer sie bekommt:** Mitglieder außer dem Autor, mit eingeschalteter
  Einstellung (`push_preferences`, ohne Zeile: an) und einem Gerät, dessen App
  die Art versteht (`push_devices.features` enthält `list_news`). Ältere
  App-Versionen melden keine Arten und bekommen nichts.
- **Wann** (alle Zeiten in `private.list_news_timing()`):

  | | |
  | --- | --- |
  | nach dem letzten Eintrag | 2 Minuten |
  | spätestens nach dem ersten | 5 Minuten |
  | Abstand, wenn der Einkauf seither angesehen wurde | 15 Minuten |
  | Abstand sonst, und nur bei weiterem Neuen | 3 Stunden |
  | danach nicht mehr gemeldet, Zustellfrist bei Apple | 4 Stunden |
  | Verweise gelöscht | 2 Tage |

Ablauf: Ein Auslöser auf `shopping_list_items` schreibt nach
`private.list_news` (nur Verweise). `private.list_news_due()` bestimmt jede
Minute frisch, wer dran ist, und lässt dabei weg, was gelöscht, abgehakt oder
archiviert ist, wessen Autor ausgetreten ist und was die Person schon gesehen
hat. Die Edge Function holt mit `list_news_claim()` ab; das setzt im selben
Schritt `private.list_notice.notified_at`. Die App meldet mit
`mark_list_seen()`, dass der Einkauf zu sehen ist und wie alt der gezeigte
Stand ist; was seitdem kam, gilt nicht als gesehen.

Der Einkauf zeigt eine Liste je Seite, der Server zählt aber je Haushalt. Die
App meldet einen Haushalt deshalb erst als gesehen, wenn eine seiner Listen
sichtbar ist und auf keiner anderen Liste desselben Haushalts ein offener
Artikel steht, der auf diesem Gerät noch nicht zu sehen war (selbst
Hinzugefügtes zählt nicht). Kommt die Mitteilung bei offener App an oder wird
sie angetippt, gleicht die App sofort ab. Das Banner bleibt
nur weg, wenn die gezeigte Liste die einzige geteilte des Haushalts ist.

Weitere Bereiche: `area` erlaubt schon `todo`. Dazu fehlen dann ein Auslöser,
ein `union all` in `list_news_due()` und der Text in `message.ts`.

### Ausrollen

In dieser Reihenfolge; jeder Schritt läuft auch ohne den nächsten:

1. Edge Function `push-dispatch` neu ausrollen (`handler.ts`, `message.ts`,
   `apns.ts`; „Verify JWT“ bleibt aus). Fehlt `list_news_claim()` noch, sendet
   sie wie bisher nur die Haushaltspunkte.
2. Migration `20261227100000_list_news.sql` im SQL-Editor ausführen. Neue
   Schlüssel oder Geheimnisse braucht es nicht.
3. App-Version, die `list_news` meldet. Vorher bekommt niemand etwas.

Abschalten, ohne etwas zurückzubauen (SQL-Editor):

```sql
alter table public.shopping_list_items disable trigger queue_news;
delete from private.list_news;
```

Wieder an: `alter table public.shopping_list_items enable trigger queue_news;`
Die Edge Function kann bleiben oder auf den alten Stand zurück; die
Haushaltspunkte laufen in jedem Fall weiter.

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
- Einkauf: Auf dem einen iPhone einen Artikel anlegen, auf dem anderen die App
  wegwischen; nach 2 bis 3 Minuten kommt genau eine Mitteilung.
- Echt: Zwei Konten im selben Haushalt auf zwei iPhones. Auf dem einen
  abhaken; nach 2 bis 3 Minuten erscheint die Mitteilung auf dem anderen.
  Database > Cron > `push-dispatch` zeigt die Läufe, Edge Functions > Logs die
  Antworten von Apple (`lists`, `sent`, `failed`, `removed`), ohne Kennungen und Texte.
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
- Für Neues auf der Einkaufsliste: bis zu 2 Tage ein Verweis auf den Eintrag
  mit Autor und Zeitpunkt; je Mitglied und Haushalt, wann zuletzt eine
  Mitteilung ging und wann der Einkauf zuletzt angesehen wurde (nur je ein
  Zeitpunkt, für andere Mitglieder nicht sichtbar; weg mit dem Austritt, dem
  Haushalt und dem Konto); die Einstellung je Person (weg mit dem Konto). An
  Apple geht nur der Name aus dem Profil, kein Artikel und kein Listenname.
- `PrivacyInfo.xcprivacy` nennt dafür „Device ID“ (verknüpft, kein Tracking,
  App-Funktion). In App Store Connect bei den Datenschutzangaben ebenso
  „Gerätekennung“ ergänzen.
- Für die Einkaufsliste kommt mit dem App-Teil „Product Interaction“ dazu
  (wann der Einkauf zuletzt angesehen wurde; verknüpft, kein Tracking,
  App-Funktion). In App Store Connect ebenso „Produktinteraktion“ ergänzen.
- Für die Datenschutzerklärung (Website), Baustein: „Wenn du einem Haushalt
  angehörst, speichern wir die Push-Kennung deines Geräts, um dir Mitteilungen
  zu senden, wenn jemand im Haushalt eine Aufgabe erledigt. Die Mitteilung
  enthält Namen, Aufgabe und Punkte und wird über den Apple Push Notification
  Service zugestellt. Du kannst sie in der App abschalten; beim Abmelden und
  mit dem Konto wird die Kennung gelöscht.“
  Dazu für die Einkaufsliste: „Setzt jemand in deinem Haushalt etwas auf eine
  geteilte Einkaufsliste, senden wir dir eine Mitteilung mit dem Namen dieser
  Person, nicht mit den Artikeln. Damit du nicht zu viele bekommst, speichern
  wir, wann du zuletzt benachrichtigt wurdest und die Liste zuletzt geöffnet
  hast. Du kannst diese Mitteilungen in der App abschalten.“
