# Konto löschen

In der App: Einstellungen > Haushalt und Konto > Konto löschen.

## Ablauf

1. Bei einer Apple-Anmeldung fragt die App noch einmal bei Apple nach. Bricht
   die Person ab, wird nichts gelöscht.
2. Die Server-Funktion `revoke-apple` widerruft die Apple-Anmeldung. Klappt das
   nicht, wird trotzdem gelöscht, und die App erklärt, wie man die Anmeldung
   selbst beendet.
3. `delete_account()` löscht das Konto. Geteilte Haushalte gehen an das
   dienstälteste Mitglied, persönliche Daten auf dem Server entfallen, auch
   die Push-Kennungen der Geräte, die Einstellung zu Mitteilungen und die
   Zeitpunkte zur Einkaufsliste (docs/push.md).
4. Auf dem Gerät verschwinden die Listen, die bei anderen Mitgliedern
   weiterleben. Eigene Listen und alle übrigen Daten bleiben.

## Einmal einrichten (Kontoinhaber)

Der Schlüssel ist geheim: nicht ins Projekt legen und niemandem schicken.

1. Migration `20261213100000_delete_account.sql` im Supabase-Projekt ausführen.
2. Apple Developer > Certificates, Identifiers & Profiles > Keys: Schlüssel mit
   "Sign in with Apple" für die App-ID `de.pasukistudio.elyra-vita` anlegen und
   die `.p8`-Datei laden (geht nur einmal). Key ID und Team ID notieren.
3. Supabase > Edge Functions > Secrets: `APPLE_TEAM_ID`, `APPLE_KEY_ID`,
   `APPLE_PRIVATE_KEY` (ganzer Inhalt der Datei).
4. Funktion `revoke-apple` mit `index.ts` und `apple.ts` anlegen, "Verify JWT"
   ausschalten: Die Funktion prüft den Aufrufer selbst beim Auth-Server.

## Prüfen

Mit einem Testkonto anmelden, eine Liste anlegen, abgleichen und das Konto
löschen. Danach darf es unter Authentication > Users nicht mehr erscheinen.
