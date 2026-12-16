// Turns what push_claim() returns into the pushes for each device.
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
