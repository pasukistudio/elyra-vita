#!/usr/bin/env python3
"""Erzeugt aus der BLS-Hauptdatei den gebündelten Grundkatalog der App.

Quelle: Max Rubner-Institut (2025): Bundeslebensmittelschlüssel (BLS), Version 4.0,
https://blsdb.de/download, Lizenz CC BY 4.0. Die Originaldateien gehören nicht ins
Repository.

    python3 -I Tools/bls_import.py <BLS_4_0_Daten_2025_DE.xlsx> \
        Elyra_Vita/Resources/BLSCatalog.json

Nur Standardbibliothek. Spalten werden über den Code am Anfang der Kopfzeile
gesucht; fehlt eine, bricht das Skript ab.
"""

import json
import re
import sys
import xml.etree.ElementTree as ET
import zipfile

NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"

# BLS-Code und erwartete Einheit, in der Reihenfolge der Felder in der Zieldatei.
NUTRIENTS = [
    ("ENERCC", "kcal"),   # Energie
    ("PROT625", "g"),     # Eiweiß
    ("CHO", "g"),         # verfügbare Kohlenhydrate
    ("FAT", "g"),         # Fett
    ("SUGAR", "g"),       # Zucker
    ("FIBT", "g"),        # Ballaststoffe
    ("FASAT", "g"),       # gesättigte Fettsäuren
    ("NACL", "g"),        # Salz (nicht Natrium, das steht in mg)
]

# Spuren und Werte unter der Bestimmungsgrenze zählen als 0, „-“ als unbekannt.
TRACES = {"TR", "<LOQ", "<LOD", "<LOD or <LOQ"}
MISSING = {"", "-"}


def read_rows(path):
    """Liefert je Zeile des ersten Blatts ein Dictionary Spalte -> Text."""
    with zipfile.ZipFile(path) as archive:
        shared = []
        if "xl/sharedStrings.xml" in archive.namelist():
            root = ET.fromstring(archive.read("xl/sharedStrings.xml"))
            for item in root.iter(NS + "si"):
                shared.append("".join(t.text or "" for t in item.iter(NS + "t")))
        with archive.open("xl/worksheets/sheet1.xml") as sheet:
            for _, element in ET.iterparse(sheet):
                if element.tag != NS + "row":
                    continue
                row = {}
                for cell in element.findall(NS + "c"):
                    column = re.match(r"[A-Z]+", cell.get("r")).group()
                    value = cell.find(NS + "v")
                    if cell.get("t") == "inlineStr":
                        row[column] = "".join(t.text or "" for t in cell.iter(NS + "t"))
                    elif value is not None:
                        text = value.text or ""
                        row[column] = shared[int(text)] if cell.get("t") == "s" else text
                yield row
                element.clear()


def find_columns(header):
    columns = {}
    for column, title in header.items():
        code = title.split(" ")[0]
        for wanted, unit in NUTRIENTS:
            # Neben jeder Wertspalte stehen „Datenherkunft“ und „Referenz“.
            if code == wanted and "[" in title:
                if not title.endswith(f"[{unit}/100g]"):
                    sys.exit(f"Unerwartete Einheit: {title}")
                columns[wanted] = column
    missing = [code for code, _ in NUTRIENTS if code not in columns]
    if missing:
        sys.exit(f"Spalten fehlen: {', '.join(missing)}")
    return columns


def number(text):
    """Zahl mit höchstens zwei Nachkommastellen; None bedeutet unbekannt."""
    text = (text or "").strip()
    if text in MISSING:
        return None
    if text in TRACES:
        return 0
    value = round(float(text.replace(",", ".")), 2)
    if value < 0:
        sys.exit(f"Negativer Wert: {text}")
    return int(value) if value == int(value) else value


def is_liquid(code, name):
    """Getränke, Trinkmilch und Säfte werden in Millilitern erfasst."""
    if "pulver" in name.lower():
        return False
    if code[0] in "NP":
        return True
    if code.startswith("M1") and name.startswith(("Milch ", "Vollmilch ", "Buttermilch")):
        return True
    first_word = re.split(r"[ ,/(]", name)[0].lower()
    return first_word.endswith(("saft", "nektar", "drink"))


def convert(rows):
    rows = iter(rows)
    columns = find_columns(next(rows))
    foods = []
    seen = set()
    for row in rows:
        code = row.get("A", "").strip()
        name = row.get("B", "").strip()
        if not code or not name:
            continue
        if code in seen:
            sys.exit(f"Doppelter BLS-Code: {code}")
        seen.add(code)
        values = [number(row.get(columns[nutrient])) for nutrient, _ in NUTRIENTS]
        if values[0] is None:  # ohne Kalorien unbrauchbar
            continue
        foods.append([code, name, int(is_liquid(code, name)), *values])
    return foods


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, target = sys.argv[1], sys.argv[2]
    foods = convert(read_rows(source))
    header = {
        "quelle": "Max Rubner-Institut (2025): Bundeslebensmittelschlüssel (BLS), Version 4.0 "
                  "— Deutsche Nährstoffdatenbank. Karlsruhe. DOI: 10.25826/Data20251217-134202-0",
        "lizenz": "CC BY 4.0, https://creativecommons.org/licenses/by/4.0/deed.de",
        "aenderungen": "Auszug, für die App aufbereitet: Code, Name und 8 Nährwerte je 100 g, "
                       "auf 2 Nachkommastellen gerundet; Spuren als 0, fehlende Werte als null; "
                       "Getränke zusätzlich als Flüssigkeit gekennzeichnet.",
        "felder": ["code", "name", "fluessig", "kcal", "eiweiss", "kohlenhydrate", "fett",
                   "zucker", "ballaststoffe", "gesaettigt", "salz"],
    }

    def compact(value):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))

    with open(target, "w", encoding="utf-8") as output:
        output.write("{")
        for key, value in header.items():
            output.write(f"{compact(key)}:{compact(value)},\n")
        output.write('"lebensmittel":[\n')
        output.write(",\n".join(compact(food) for food in foods))
        output.write("\n]}\n")
    print(f"{len(foods)} Lebensmittel nach {target} geschrieben.")


if __name__ == "__main__":
    main()
