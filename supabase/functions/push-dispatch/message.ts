// Turns what push_claim() and list_news_claim() return into the pushes for each device.
import type { Environment, Push } from "./apns.ts";

/** One group from push_claim(): what one person did in one household. */
export interface Claimed {
  household: string;
  household_name: string | null;
  user_name: string;
  items: { task: string; day: string; title: string; points: number; list: string }[];
  devices: { token: string; environment: Environment; alert: boolean }[];
}

/** At most this many done tasks go into one payload (Apple allows 4 KB). */
export const maxDone = 30;

/**
 * Names and titles have no length limit in the database. Apple rejects
 * payloads over 4 KB (PayloadTooLarge), and a claimed group is never sent
 * again, so long texts are cut here.
 */
export const maxName = 40;

/** Shortens to at most `max` characters (not UTF-16 units), with "…". */
export function clip(value: string, max = maxName): string {
  const characters = Array.from(value.trim());
  return characters.length <= max ? characters.join("") : `${characters.slice(0, max - 1).join("").trimEnd()}…`;
}

/** "Wäsche", "Wäsche und Müll", "Wäsche, Bad und Müll", "Wäsche, Bad und 2 weitere Aufgaben". */
export function taskList(titles: string[]): string {
  const names = titles.map((title) => clip(title) || "eine Aufgabe");
  if (names.length <= 1) return names[0] ?? "eine Aufgabe";
  if (names.length <= 3) return `${names.slice(0, -1).join(", ")} und ${names[names.length - 1]}`;
  return `${names.slice(0, 2).join(", ")} und ${names.length - 2} weitere Aufgaben`;
}

export function text(group: Claimed): { title: string; body: string } {
  // The same task twice (on demand) is named once, its points count twice.
  const titles = [...new Set(group.items.map((item) => item.title))];
  const points = group.items.reduce((sum, item) => sum + item.points, 0);
  const lists = [...new Set(group.items.map((item) => item.list))];
  const name = clip(group.user_name) || "Jemand";
  return {
    title: lists.length === 1 && lists[0].trim() ? clip(lists[0]) : clip(group.household_name ?? "") || "Haushalt",
    body: `${name} hat ${taskList(titles)} gemacht (+${points})`,
  };
}

export function pushes(group: Claimed): Push[] {
  if (group.items.length === 0) return [];
  // Lets the other devices withdraw their reminders for these rounds.
  const vita = {
    kind: "chores",
    done: group.items.slice(0, maxDone).map((item) => ({ task: item.task, day: item.day })),
  };
  const { title, body } = text(group);
  return group.devices.map((device) => ({
    token: device.token,
    environment: device.environment,
    kind: device.alert ? "alert" : "background",
    payload: device.alert
      ? {
        aps: {
          alert: { title, body },
          sound: "default",
          "thread-id": `chores-${group.household}`,
          "content-available": 1,
        },
        vita,
      }
      : { aps: { "content-available": 1 }, vita },
  }));
}

/** One message from list_news_claim(): someone put something on a shared list. */
export interface ListNews {
  household: string;
  area: string;
  /** Profile names, first entry first; empty for someone without a name. */
  authors: string[];
  /** Seconds after which the message is stale. */
  expires_in: number;
  devices: { token: string; environment: Environment }[];
}

/** Title and end of the sentence per area. An area missing here is not sent. */
const areas: Record<string, { title: string; added: string }> = {
  shopping: { title: "Einkauf", added: "etwas auf die Einkaufsliste gesetzt." },
};

/** "Anna hat", "Anna und Ben haben", "Anna und 2 weitere haben", "Jemand hat". */
export function whoAdded(authors: string[]): string {
  const names = authors.map((name) => clip(name)).filter((name) => name);
  if (authors.length <= 1) return `${names[0] ?? "Jemand"} hat`;
  if (names.length === 0) return "Mehrere Personen haben";
  if (authors.length === 2) return `${names[0]} und ${names[1] ?? "jemand anderes"} haben`;
  return `${names[0]} und ${authors.length - 1} weitere haben`;
}

/** Never names items, how many there are, or the list. */
export function listPushes(news: ListNews): Push[] {
  if (!Object.hasOwn(areas, news.area)) return [];
  const { title, added } = areas[news.area];
  const id = `${news.area}-${news.household}`;
  return news.devices.map((device) => ({
    token: device.token,
    environment: device.environment,
    kind: "alert",
    collapseID: id,
    expiresIn: news.expires_in,
    payload: {
      aps: {
        alert: { title, body: `${whoAdded(news.authors)} ${added}` },
        sound: "default",
        "thread-id": id,
        "interruption-level": "active",
      },
      vita: { kind: "list_news", area: news.area, household: news.household },
    },
  }));
}
