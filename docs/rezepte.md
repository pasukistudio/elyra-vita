# Rezepte im Abgleich (Issue #26, Stufe 2)

Plan: `Ablage/Plan-Rezepte-Abgleich.md`. Umgesetzt in sechs Schritten
(Vorarbeit, Server-Tabellen, persönlicher Abgleich, erster Abgleich ohne
Duplikate, Teilen im Haushalt, Texte). Eigene Fotos gibt es nicht; abgeglichen
wird nur die Bild-Adresse.

## Was abgeglichen wird

- Rezepte mit Titel, Notiz, Portionen, Zeit, Kategorie, Bild-Adresse, Quelle,
  Favorit, Nährwerten je Portion; Zutaten und Schritte als JSON im Rezept.
- Rezeptbücher (Name) und Bucheinträge (feste ID aus Buch und Rezept).
- Nicht: Anzeige, Filter, Kochmodus, Import-Entwürfe, Ernährungseinträge.

## Erster Abgleich ohne Duplikate

Einmal je Konto und Gerät, nach dem ersten Herunterladen: Ein lokales Rezept,
das der Server nicht kennt, mit gleichem Titel (ohne Groß/Klein und
Leerzeichen) und denselben Zutaten wird durch das Rezept vom Server ersetzt.
Buchzuordnungen gehen mit, der Favorit bleibt, Bücher mit gleichem Namen werden
eins. Ähnliche Rezepte bleiben beide.

## Teilen im Haushalt

Nur ganze Bücher (`share_recipe_book`), wie bei den Listen: Buch und Rezepte
werden im Haushalt neu angelegt, die persönlichen gelten als gelöscht. Ein
Rezept aus dem Buch, das auch in anderen persönlichen Büchern lag, fällt dort
heraus; die App sagt das vorher an. Der Favorit gilt im Haushalt für alle. Ein
neues Rezept in einem Haushaltsbuch gehört dem Haushalt. Wer den Haushalt
verlässt, verliert die geteilten Bücher auf seinen Geräten; im Haushalt bleiben
sie.

## Grenzen

Je Bereich (persönlich oder Haushalt) höchstens 5.000 Rezepte und 200 Bücher;
dazu Längen und Anzahl der Zutaten und Schritte (siehe
`20261224100000_recipes.sql`). Was nicht passt, bleibt auf dem Gerät und hält
den Abgleich nicht an. Die Einstellungen (Konto) nennen dann Anzahl und Grund.

## Texte (Entwürfe, noch nicht veröffentlicht)

### Datenschutzerklärung, Absatz „Rezepte“

> Wenn du mit einem Konto angemeldet bist, speichern wir deine Rezepte und
> Rezeptbücher auf unserem Server in der EU (Supabase, Region Europa), damit sie
> auf allen deinen Geräten gleich sind. Dazu gehören Titel, Zutaten, Schritte,
> Notizen, Nährwerte, die Adresse eines Bildes und die Quelle, aus der du ein
> Rezept übernommen hast. Teilst du ein Rezeptbuch mit deinem Haushalt, sehen
> und ändern alle Mitglieder dieses Haushalts das Buch und seine Rezepte.
> Gelöschte Rezepte werden zunächst als gelöscht markiert, damit deine anderen
> Geräte davon erfahren, und spätestens nach 30 Tagen geleert; mit deinem Konto
> werden deine persönlichen Rezepte vollständig gelöscht. Bilder speichern wir
> nicht: Die App lädt sie beim Anzeigen direkt von der angegebenen Adresse;
> dabei erfährt der Betreiber dieser Website deine IP-Adresse.

### Nutzungsbedingungen, ein Satz

> Für Rezepte und andere Inhalte, die du in der App speicherst oder mit deinem
> Haushalt teilst, bist du selbst verantwortlich; übernimm fremde Rezepte nur
> für den privaten Gebrauch und achte auf die Rechte der Urheber.

### App-Store-Datenschutzangaben

- „Sonstige Nutzerinhalte“ ist schon angegeben (für die Listen) und steht auch
  in `PrivacyInfo.xcprivacy`. Rezepte und Rezeptbücher fallen darunter: mit der
  Identität verknüpft, kein Tracking, Zweck „App-Funktionalität“. In App Store
  Connect nur prüfen, dass die Angabe so steht; neu anzulegen ist nichts.
- Fotos oder Bilder werden nicht erhoben (nur eine Web-Adresse).

## Einspielen auf dem Server

Reihenfolge, jeweils erst nach Freigabe:

1. `20261224100000_recipes.sql` einspielen, danach
   `supabase/checks/check-recipes.sql` im SQL-Editor ausführen: Ergebnis ist
   eine Ausnahme mit „ERGEBNIS fehlgeschlagen=0“; es bleibt nichts gespeichert.
2. `20261225100000_share_recipe_book.sql` einspielen, danach
   `supabase/checks/check-share-recipe-book.sql` ebenso.

Vorher lokal: `sh supabase/checks/lokal/pruefen.sh`. Solange die erste
Migration fehlt, gleicht die App keine Rezepte ab und bietet kein Teilen an;
fehlt nur die zweite, meldet das Teilen einen Fehler, der Abgleich läuft.
