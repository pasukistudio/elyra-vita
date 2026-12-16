#!/bin/sh
# Spielt alle Migrationen in ein frisches, lokales Postgres ein und führt die
# Prüfskripte aus. Braucht nur Postgres (initdb, pg_ctl, psql), kein Konto und
# kein Docker. Das echte Projekt wird nicht berührt.
#
#   sh supabase/checks/lokal/pruefen.sh
#
# Jedes Prüfskript endet mit "ERGEBNIS fehlgeschlagen=0", wenn alles besteht.
# Prüfskripte in lokal/ (check-*.sql) laufen nur hier, etwa mit zwei
# Verbindungen über dblink.
#
# Für Migrationen, die vorhandene Zeilen umschreiben: Liegt in
# lokal/migrationen/ eine Datei <Migration>.vorher.sql, legt sie vor dieser
# Migration Zeilen an; <Migration>.nachher.sql prüft sie danach und räumt sie
# wieder weg. Scheitert die Prüfung, bricht das Skript ab.
set -eu

# Ohne gültige Locale startet Postgres auf macOS nicht; englische Meldungen,
# weil die Prüfskripte Fehlermeldungen wörtlich vergleichen.
export LC_ALL=en_US.UTF-8

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/vita-pg.XXXXXX")
port=${PORT:-54329}

cleanup() {
    pg_ctl -D "$work/data" -m immediate stop >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

initdb -D "$work/data" -U postgres -A trust --locale=en_US.UTF-8 -E UTF8 >/dev/null
pg_ctl -D "$work/data" -o "-p $port -k $work -c listen_addresses=''" -l "$work/log" -w start >/dev/null

run() {
    psql -X -q -v ON_ERROR_STOP=1 -h "$work" -p "$port" -U postgres -d postgres "$@"
}

run -f "$here/supabase-nachbau.sql"
for migration in "$root"/supabase/migrations/*.sql; do
    name=$(basename "$migration" .sql)
    echo "Migration $name.sql"
    if [ -f "$here/migrationen/$name.vorher.sql" ]; then
        run -f "$here/migrationen/$name.vorher.sql" >/dev/null
    fi
    grep -v -i -e "create extension if not exists pg_cron" -e "create extension if not exists pg_net" \
        "$migration" | run >/dev/null
    if [ -f "$here/migrationen/$name.nachher.sql" ]; then
        run -f "$here/migrationen/$name.nachher.sql"
        echo "  $name.nachher.sql: bestanden"
    fi
done

status=0
# Danach die nur lokal laufenden Prüfungen (z. B. mit zwei Verbindungen).
for check in "$root"/supabase/checks/check-*.sql "$here"/check-*.sql; do
    # Das Skript endet absichtlich mit einer Ausnahme; die Meldung ist das Ergebnis.
    result=$(run -f "$check" 2>&1 || true)
    line=$(printf '%s\n' "$result" | grep -o 'ERGEBNIS fehlgeschlagen=[0-9]*.*' || true)
    echo "$(basename "$check"): ${line:-kein Ergebnis}"
    case "$line" in
        "ERGEBNIS fehlgeschlagen=0"*) ;;
        *) status=1; printf '%s\n' "$result" | tail -5 ;;
    esac
done
exit $status
