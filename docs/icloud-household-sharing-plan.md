# iCloud-Haushalt und kontrollierte Freigaben

## Ziel

Eine Person kann einen Haushalt anlegen und andere iCloud-Nutzer einladen. Inhalte werden standardmäßig privat gespeichert. Nur explizit ausgewählte To-do-Listen, Einkaufslisten, Rezeptbücher und Rezepte werden in die gemeinsame CloudKit-Datenhierarchie gespiegelt.

## Warum ein eigener Share-Bereich

Der bestehende SwiftData-Container synchronisiert persönliche Daten im privaten CloudKit-Bereich. Ein Freigabe-Flag würde keine Berechtigung vergeben und könnte versehentlich private Daten sichtbar machen. Der Haushalt wird deshalb als CloudKit-Share-Wurzel modelliert; ausgewählte Inhalte werden als eigene gemeinsame Records gespiegelt.

## Nutzerfluss

1. Einstellungen → Haushalt & Teilen.
2. Haushalt anlegen.
3. Person über die native CloudKit-Einladung einladen.
4. Nach der Einladung „Inhalte verwalten“ öffnen.
5. Listen, Rezeptbücher oder einzelne Rezepte auswählen.
6. Pro Auswahl „Nur ansehen“ oder „Bearbeiten“ setzen.
7. Änderungen werden offline vorgemerkt und bei verfügbarer iCloud-Verbindung synchronisiert.

## Datenregeln

- Kein Grant bedeutet privat.
- Ein Grant referenziert nur die lokale UUID und niemals ein komplettes persönliches Modell.
- Beim Teilen einer Liste werden die zugehörigen Aufgaben/Artikel als abhängige Records gespiegelt.
- Beim Teilen eines Rezeptbuchs werden nur seine Memberships und die darin enthaltenen Rezepte gespiegelt.
- Beim Entfernen einer Freigabe wird der gemeinsame Spiegel gelöscht; der private Originalinhalt bleibt erhalten.
- Konflikte werden anhand von `updatedAt` und einer deterministischen Last-Writer-Regel behandelt.

## Umsetzung in Schichten

### 1. Lokale Freigabeverwaltung

`Household` und `SharedResourceGrant` bilden die lokale Auswahl ab. Diese Schicht ist jetzt vorhanden und bleibt auch bei fehlender iCloud-Verbindung bedienbar.

### 2. CloudKit-Share

Ein `CKShare` mit einem Haushalt als Root-Record wird im privaten CloudKit-Container angelegt. `UICloudSharingController` übernimmt Einladungen, Teilnehmer und Rollen. Dafür ist `CKSharingSupported` bereits im Info.plist registriert. Die Root-Share-Anbindung ist jetzt vorbereitet; die eigentliche Inhalts-Spiegelung folgt separat.

### 3. Gemeinsamer Spiegel

Ein eigener Mapper schreibt nur ausgewählte Ressourcen in die Shared Database. Der Mapper arbeitet idempotent, damit Wiederholungen nach Offline-Phasen keine Duplikate erzeugen.

### 4. Empfang und Auflösung

Akzeptierte Shares werden beim App-Start und bei Rückkehr in den Vordergrund erkannt. Gemeinsame Records werden in den lokalen Lesemodellen aktualisiert; private Bearbeitungen bleiben getrennt und werden abhängig von der Grant-Berechtigung in den Share zurückgeschrieben.

## Vor dem produktiven Einsatz zu prüfen

- CloudKit-Schema und Shared Database im CloudKit Dashboard.
- Zwei echte iPhones mit unterschiedlichen iCloud-Accounts.
- Einladung, Annahme, Offline-Änderung und Konfliktfall.
- Entfernen einer Freigabe auf Besitzer- und Teilnehmergerät.
- Migration bestehender Daten ohne Sichtbarkeitsänderung.
