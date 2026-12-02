# Testbericht Elyra Vita (01.12.2026)

Stand: Zweig `feature/icloud-household-sharing` (7afffaa), Simulator
iPhone 17e mit iOS 27.2, ohne iCloud und ohne Health-Freigabe, mit Testdaten.

## Wie geprüft

- Build, 40 Unit-Tests, 6 UI-Testläufe: ohne Fehler.
- Automatisierter Durchlauf durch die Bereiche in einer Wegwerf-Kopie.
- Verdachtsfälle aus dem Code mit eigenen Tests nachgestellt.
- Code durchgesehen, vor allem die Logik; nicht jede Zeile.

## Seitdem behoben (Zweig `feature/supabase`)

- **F1:** Die Packungsangabe entscheidet, sonst der Name wortweise.
- **F2:** Zutaten werden nur noch über ganze Wörter zugeordnet. Zusammen-
  setzungen wie „Vollmilch“ bleiben jetzt unerkannt statt falsch gerechnet.
- **C1:** Eingetragene Produkte werden markiert und nicht erneut gebucht. Mit
  dem Scanner nicht ausprobiert.

- **C8:** Beim Öffnen eines Eintrags bleiben die gespeicherten Nährwerte
  unverändert. Bei Rezepteinträgen („Portion“) wären sie sonst auf rund ein
  Hundertstel gefallen; jetzt rechnen sie sich anteilig aus dem gespeicherten
  Wert. Nur mit Tests geprüft, nicht in der Oberfläche.
- **F8:** „1.000“ gilt als 1000, „1.000,5“ als 1000,5; „0.500“ bleibt 0,5. Alle
  Zahlenfelder nutzen dieselbe Regel.
- **C5:** Mengen mit Dezimalstellen und „Portion(en)“ im Tageslogbuch.
- **IDs:** Ernährung, Wasser, Gewicht und Einstellungen haben jetzt eine eigene
  ID (Vorbereitung für Supabase). Auf einem Gerät mit alten Daten müssen die
  Einträge vorher weg, sonst bekommen sie alle dieselbe ID.

- **F5, F6:** Die Serie bei „Bestimmte Wochentage“ bricht bei einem verpassten
  Pflichttag ab (ein heute noch offener Tag zählt nicht als verpasst).
  Gewohnheiten sind vor ihrem Startdatum nicht fällig; Bearbeiten setzt das
  Startdatum nicht mehr zurück.
- **C2, C3:** Wöchentliche und monatliche Gewohnheiten planen die nächsten sechs
  Erinnerungen voraus. Ist eine tägliche Gewohnheit schon erledigt, bevor die
  Erinnerung fällig wäre, klingelt sie heute nicht mehr; dann liegen die
  nächsten 14 Tage einzeln bereit. Nur im Plan geprüft, nicht als zugestellte
  Mitteilung.
- **C4, F11:** Feste Sortierung der Einkaufsliste; der Hinweis zu abgelehnten
  Mitteilungen erscheint einmal statt bei jedem Öffnen.

- **F4, F3:** Die Onlinesuche nutzt den neuen Suchdienst von Open Food Facts
  (der alte antwortet seit Tagen mit Fehler 503) und fällt nur im Notfall auf
  den alten zurück. Treffer zeigen zuerst Name, Marke und Einheit; die Nährwerte
  lädt die App beim Antippen, weil der Dienst bei Abrufen je Treffer rasch
  bremst (Fehler 429). Ein unlesbares Produkt verwirft nicht mehr die ganze
  Antwort. Gegen den echten Dienst geprüft (15 Treffer in unter einer Sekunde),
  nicht im Erfassen-Dialog der App von Hand.
- **F7:** Rezeptimport liest `&amp;`/`&#39;`, Dauern wie `P0DT1H30M`, Anleitungen
  in Abschnitten und trennt Menge, Einheit und Name („1 große Zwiebel“,
  „½ TL Salz“). Nur mit nachgestellten Seiten geprüft, nicht mit einer echten.
- **C6, C7:** Alle Favoriten stehen in der Auswahl. Der Kochtimer rechnet mit
  einem Endzeitpunkt (stimmt nach dem Hintergrund) und meldet das Ende per
  Mitteilung. Die Mitteilung selbst ist nicht auf einem Gerät geprüft.

- **F9, F10:** Die App ist auf Deutsch als Entwicklungssprache gestellt, Datum
  und Zahlen laufen auf deutsch, der Knopf heißt „Bearbeiten“. Titel in Dialogen
  sind kurz („Mahlzeit“, „Gewohnheit“, „Rezept“), damit nichts abgeschnitten
  wird. Der Anzeigename ist „Elyra Vita“.
- **Neu:** Gewichtskarte auf der Startseite (letzte Messung, Änderung,
  Verlauf), „Suchen“ und „Scannen“ in der Ernährung (Scannen startet die
  Kamera; im Simulator nicht prüfbar), Aufgaben als Karten mit Schnelleingabe,
  Rezeptseite mit Kacheln für Portionen, Zeit und Kalorien.

- **Smarte Einkaufsliste:** Artikel werden automatisch Abteilungen zugeordnet
  (Obst & Gemüse, Brot & Backwaren, Kühlregal, Fleisch & Fisch, Tiefkühl,
  Vorrat, Getränke, Süßes & Snacks, Haushalt & Drogerie, Sonstiges), in der
  Reihenfolge eines Supermarkt-Rundgangs, auf der Karte und in der Liste. Die
  Abteilung lässt sich über das Kontextmenü ändern; die Wahl gilt künftig für
  denselben Namen. Derselbe offene Artikel wird zusammengezählt (auch 200 g und
  1 kg zu 1,2 kg), das Schnellfeld zeigt Vorschläge, Brüche wie „1/2“ und „1½“
  aus Rezepten werden richtig gelesen. Die Erkennung beruht auf einer deutschen
  Stichwortliste; unbekannte Wörter landen in „Sonstiges“. Dauerartikel:
  Im Kontextmenü eines Artikels „Als Dauerartikel merken“ (mit Menge und
  Einheit); fehlt er später auf der Liste, steht er als Chip zum Antippen bereit.
  Nicht dabei: Teilen (kommt mit Supabase).

- **Barcode:** Ein unbekannter Barcode (Status 404) gilt nicht mehr als
  „nicht erreichbar“, sondern führt zu „Eigenes Lebensmittel anlegen“. Auf dem
  iPhone bestätigt: Frischkäse und die Suche funktionieren, ebenso Einkaufsliste
  und Gewohnheitserinnerung.
- **Aufgeräumt:** Die unerreichbare alte Seite „Fortschritt“ ist entfernt (die
  Gewichtskarte öffnet die Gesundheitsansicht mit Logbuch). Das Rezeptformular
  nennt jetzt, was zum Sichern fehlt. README aktualisiert.

## Was funktioniert

Wasser erfassen und Verlauf, Mahlzeit aus der eingebauten Liste erfassen und
zum Bearbeiten öffnen, Gewohnheit anlegen, Einkaufsliste mit Artikel,
To-do-Liste mit Aufgabe, Rezept anlegen, Detailseite, Kochmodus bis zur Frage
nach den Portionen, Einstellungen, Haushalt lokal anlegen.

## Fehler, nachgestellt

| Nr. | Fehler | Gewicht |
|---|---|---|
| F1 | Produkte aus Open Food Facts werden oft als Flüssigkeit (ml) geführt: „Schokolade“, „Vollkornbrot“, „Low Fat“, „Gouda Holland“. Grund: Die Suche nach „ol“ und „ l“ trifft Wortteile. | hoch |
| F2 | Nährwertberechnung für Rezepte ordnet „Basmatireis“, „Weizenmehl“, „Eiswürfel“ und „Speiseöl“ dem Lebensmittel „Ei“ zu. | hoch |
| F3 | Ein einziges Produkt mit Zahl als Text lässt die ganze Onlinesuche scheitern (mit nachgestellter Antwort). | mittel |
| F4 | Onlinesuche war beim Test nicht nutzbar: Der Dienst antwortete der App mit Status 503. Die App nutzt dessen alte Suchadresse; ein Einzelabruf per Nummer ging. | mittel |
| F5 | Serie bei „Bestimmte Wochentage“ überspringt verpasste Tage (Montag erledigt, Mittwoch verpasst: Serie bleibt 1). | mittel |
| F6 | Gewohnheit gilt auch an Tagen vor ihrem Startdatum als fällig. | niedrig |
| F7 | Rezeptimport: `&amp;` bleibt stehen, Dauer im Format `P0DT1H30M` ergibt 0 Minuten, gegliederte Anleitungen verlieren ihre Schritte, „1 große Zwiebel“ ergibt die Einheit „große“. | mittel |
| F8 | „1.000“ wird als 1 gelesen, „1.000,5“ gar nicht. | niedrig |
| F9 | Datum erscheint englisch („1. Dec 2026“), Knöpfe heißen „Edit“: Die App ist nicht als deutsch eingerichtet. | mittel |
| F10 | Abgeschnittene Titel („Mahlzeit er…“, „Neue Gewoh…“, „Fertig gek…“), „Auswählen“ bricht um. | niedrig |
| F11 | Bei abgelehnten Mitteilungen erscheint der Hinweis beim Öffnen der Planung immer wieder. | niedrig |

## Fehler laut Code, nicht nachgestellt

| Nr. | Fehler | Gewicht |
|---|---|---|
| C1 | Kochmodus: „Alle als gegessen eintragen“ und danach „Kochen abschließen“ trägt die gescannten Produkte doppelt ein. | hoch |
| C2 | Erinnerungen für wöchentliche und monatliche Gewohnheiten: Es wird nur die nächste geplant. Ohne Öffnen der App folgt keine weitere. | mittel |
| C3 | Tägliche Erinnerungen kommen auch, wenn die Gewohnheit schon erledigt ist. | niedrig |
| C4 | Einkaufsliste: Die Sortierregel ist widersprüchlich, die Reihenfolge kann springen. | mittel |
| C5 | Tageslogbuch rundet Mengen auf ganze Zahlen (1,5 Stück erscheint als 2; eine halbe Portion als 0). Einheit „portion“ steht unübersetzt da. | mittel |
| C6 | Favoriten in der Lebensmittelauswahl zeigen höchstens 5. | niedrig |
| C7 | Küchen-Timer läuft nur im geöffneten Kochmodus, ohne Mitteilung im Hintergrund. | mittel |
| C8 | Beim Bearbeiten eines Eintrags können gespeicherte Nährwerte durch die des Lebensmittels ersetzt werden. Erst nachprüfen. | offen |
| C9 | Haushaltsfreigabe über CloudKit: Einladen, Annehmen und Abgleich sind fehlerhaft angelegt. Entfällt mit Supabase. | entfällt |

## Was fehlt oder unfertig ist

- Pro: Kein Produkt verfügbar („Pro ist derzeit nicht verfügbar“, im
  Simulator ohne Store-Konfiguration).
- Datenschutz- und Projektlinks in den Einstellungen nicht geprüft.
- Icon-Entwürfe werden mit in die App gepackt.

## Nicht getestet

Barcode-Scanner und Kamera, HealthKit mit Daten, Mitteilungen tatsächlich
zugestellt, iCloud-Abgleich, Einladung mit zweitem Konto, Käufe, iPad,
iOS 18.6, helles Erscheinungsbild, Bedienungshilfen, Gewicht erfassen,
eigene Lebensmittel, Favoriten, Rezeptbücher, Löschen von Einträgen.
