import { DateTime, IANAZone } from "luxon";

/**
 * The single place in the app that knows how timezones work.
 *
 * Photos carry a wall-clock date + time (what the camera showed) plus an IANA
 * zone name. The UTC offset is always *derived* from those three at the moment
 * it's needed — never stored as the source of truth, because a zone's offset
 * depends on the instant (DST). `utcOffset` in the DB is a frozen snapshot of
 * that derivation, written to EXIF; it is not authoritative.
 *
 * Nothing outside this module should construct a Date from photo metadata.
 */

/** Used when a photo has a date but no time set. */
const DEFAULT_TIME = "00:00:00";

const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * Build the instant for a wall-clock date + time interpreted in `zone`.
 *
 * DST edge cases are resolved here, deterministically:
 * - Ambiguous times (the repeated hour at fall-back) resolve to the *earlier*
 *   instant, i.e. still-DST. A camera that reads 01:30 twice recorded the first.
 * - Nonexistent times (the skipped hour at spring-forward) shift forward to the
 *   post-transition offset rather than becoming invalid.
 *
 * This can't be left to luxon: for an ambiguous time it picks whichever offset
 * the zone is using *today*, so the same photo would get -06:00 if edited in
 * summer and -07:00 if edited in winter.
 *
 * Returns null if the inputs don't parse or the zone is unknown.
 */
export function zonedInstant(
  date: string | null,
  time: string | null,
  zone: string | null
): DateTime | null {
  if (!date || !zone) return null;
  const ianaZone = IANAZone.create(zone);
  if (!ianaZone.isValid) return null;
  // Parsing as UTC gives the wall-clock fields as a plain number, free of any zone.
  const wall = DateTime.fromISO(`${date}T${time ?? DEFAULT_TIME}`, { zone: "UTC" });
  if (!wall.isValid) return null;
  const wallMs = wall.toMillis();

  // Every offset that could apply near this wall time. A transition is never
  // closer than a day to another one, so the offsets a day either side cover it.
  const offsets = new Set([
    ianaZone.offset(wallMs - DAY_MS),
    ianaZone.offset(wallMs),
    ianaZone.offset(wallMs + DAY_MS),
  ]);
  // An offset is a real reading of this wall time if the zone actually uses
  // that offset at the instant it implies. Two matches: ambiguous. None: a gap.
  const instants = [...offsets]
    .filter((offset) => ianaZone.offset(wallMs - offset * 60_000) === offset)
    .map((offset) => wallMs - offset * 60_000);

  const millis = instants.length > 0
    ? Math.min(...instants)
    // In a gap, read the time with the pre-transition offset; viewed in the
    // zone that lands just past the jump (02:30 MST shows as 03:30 MDT).
    : wallMs - ianaZone.offset(wallMs - DAY_MS) * 60_000;
  const dt = DateTime.fromMillis(millis, { zone: ianaZone });
  return dt.isValid ? dt : null;
}

/**
 * The UTC offset ("-06:00") that applies to this photo, resolved at its actual
 * capture instant rather than at an arbitrary reference point in the day.
 */
export function utcOffsetFor(
  date: string | null,
  time: string | null,
  zone: string | null
): string | null {
  const dt = zonedInstant(date, time, zone);
  return dt ? dt.toFormat("ZZ") : null;
}

/** Unix epoch seconds for a wall-clock date + time in `zone`. */
export function toUtcSeconds(
  date: string | null,
  time: string | null,
  zone: string | null
): number | null {
  const dt = zonedInstant(date, time, zone);
  return dt ? Math.round(dt.toSeconds()) : null;
}

/** Minutes east of UTC for a stored "±HH:MM" offset, null if unrecognised. */
export function offsetToMinutes(utcOffset: string): number | null {
  const m = utcOffset.match(/^([+-])(\d{2}):(\d{2})$/);
  if (!m) return null;
  const sign = m[1] === "-" ? -1 : 1;
  return sign * (parseInt(m[2], 10) * 60 + parseInt(m[3], 10));
}

/** Render a stored "±HH:MM" offset as "UTC−8" / "UTC+5:30", null if unrecognised. */
export function formatUtcOffset(utcOffset: string): string | null {
  const minutes = offsetToMinutes(utcOffset);
  return minutes === null ? null : formatOffsetLabel(minutes);
}

/**
 * Re-express a wall-clock time in `zone` while preserving the instant it names
 * under `utcOffset`. This is the "adjust clock time" half of a timezone change:
 * the moment of capture stays fixed and the displayed time moves.
 */
export function wallClockInZone(
  date: string,
  time: string,
  utcOffset: string,
  zone: string
): { date: string; time: string } | null {
  const millis = instantFromStoredOffset(date, time, utcOffset);
  if (millis === null) return null;
  const dt = DateTime.fromMillis(millis, { zone });
  if (!dt.isValid) return null;
  return { date: dt.toFormat("yyyy-MM-dd"), time: dt.toFormat("HH:mm:ss") };
}

/**
 * Wall-clock date/time and frozen offset for a UTC instant viewed in `zone` —
 * the inverse of toUtcSeconds, used when the instant (not the wall clock) is
 * the source of truth, e.g. a GPX track point.
 */
export function wallClockFromUtcSeconds(
  utcSecs: number,
  zone: string
): { date: string; time: string; utcOffset: string } | null {
  const dt = DateTime.fromSeconds(utcSecs, { zone });
  if (!dt.isValid) return null;
  return {
    date: dt.toFormat("yyyy-MM-dd"),
    time: dt.toFormat("HH:mm:ss"),
    utcOffset: dt.toFormat("ZZ"),
  };
}

/** Milliseconds for a stored date + time + frozen offset, as written to EXIF. */
export function instantFromStoredOffset(
  date: string | null,
  time: string | null,
  utcOffset: string | null
): number | null {
  if (!date || !time || !utcOffset) return null;
  const dt = DateTime.fromISO(`${date}T${time}${utcOffset}`, { setZone: true });
  return dt.isValid ? dt.toMillis() : null;
}

/**
 * Shift a wall-clock time by whole hours *within its zone*, so crossing a DST
 * boundary moves by one wall-clock hour rather than a naive 3600 seconds.
 * Day rollover falls out of the zone arithmetic instead of being hand-rolled.
 */
export function shiftWallClock(
  date: string,
  time: string,
  zone: string | null,
  hours: number
): { date: string; time: string } | null {
  // With no zone we still want the increment to work; UTC gives DST-free
  // arithmetic with correct day rollover, which is the best available answer.
  const dt = zonedInstant(date, time, zone ?? "UTC");
  if (!dt) return null;
  const shifted = dt.plus({ hours });
  return { date: shifted.toFormat("yyyy-MM-dd"), time: shifted.toFormat("HH:mm:ss") };
}

/**
 * Which day a photo lands in when viewed through the working timezone.
 * Falls back to the raw capture date when the photo has no resolvable instant.
 */
export function dayKeyIn(
  date: string | null,
  time: string | null,
  utcOffset: string | null,
  workingZone: string
): string {
  if (!date) return "no-date";
  const millis = instantFromStoredOffset(date, time, utcOffset);
  if (millis === null) return date;
  const inZone = DateTime.fromMillis(millis, { zone: workingZone });
  return inZone.isValid ? inZone.toFormat("yyyy-MM-dd") : date;
}

/** Human date-block heading, e.g. "Friday, July 3, 2026". */
export function formatDayKey(dateKey: string): string {
  const dt = DateTime.fromISO(dateKey);
  return dt.isValid ? dt.toFormat("cccc, LLLL d, yyyy") : dateKey;
}

export type ZoneOffsetLabel = {
  /**
   * Zone abbreviation for the instant, e.g. "MDT" — or null for zones where
   * ICU has no real abbreviation and just echoes the offset ("GMT+9").
   */
  abbr: string | null;
  /** Offset for display, e.g. "UTC−6" or "UTC+5:30". */
  offset: string;
};

/** "MDT UTC−6", or just "UTC+9" where the zone has no distinct abbreviation. */
export function formatZoneOffset(label: ZoneOffsetLabel): string {
  return label.abbr ? `${label.abbr} ${label.offset}` : label.offset;
}

/** Render an offset in minutes as "UTC−6" / "UTC+5:30" (true minus sign). */
function formatOffsetLabel(offsetMinutes: number): string {
  const sign = offsetMinutes < 0 ? "−" : "+";
  const abs = Math.abs(offsetMinutes);
  const hours = Math.floor(abs / 60);
  const mins = abs % 60;
  return mins === 0 ? `UTC${sign}${hours}` : `UTC${sign}${hours}:${String(mins).padStart(2, "0")}`;
}

/**
 * Session-lifetime caches behind resolveZoneOffsets, which runs on every
 * keystroke of the timezone search across hundreds of zones and every distinct
 * capture timestamp in the selection. Both cached values are pure functions of
 * their keys, and typing only narrows the zone list while the selection stays
 * fixed, so after the first pass a keystroke is almost entirely cache hits.
 *
 * The abbreviation is the expensive one: `offsetNameShort` makes luxon
 * construct a fresh Intl.DateTimeFormat per call — around a millisecond each.
 * It is keyed per (zone, offset) because the abbreviation is fully determined
 * by the zone and which offset variant is in effect.
 */
const zoneOffsetCache = new Map<string, number | null>();
const zoneAbbrCache = new Map<string, string | null>();

/** Offset in minutes for a wall-clock timestamp in `zone`, null if invalid. */
function cachedOffset(zone: string, date: string, time: string | null): number | null {
  const key = `${zone}|${date}T${time ?? ""}`;
  let offset = zoneOffsetCache.get(key);
  if (offset === undefined) {
    const dt = zonedInstant(date, time, zone);
    offset = dt ? dt.offset : null;
    zoneOffsetCache.set(key, offset);
  }
  return offset;
}

function cachedAbbr(
  zone: string,
  offsetMinutes: number,
  date: string,
  time: string | null
): string | null {
  const key = `${zone}|${offsetMinutes}`;
  let abbr = zoneAbbrCache.get(key);
  if (abbr === undefined) {
    const raw = zonedInstant(date, time, zone)?.offsetNameShort ?? "";
    // ICU falls back to "GMT+9" for zones without a real abbreviation;
    // that would just duplicate the offset we already render.
    abbr = /^(GMT|UTC)/.test(raw) ? null : raw;
    zoneAbbrCache.set(key, abbr);
  }
  return abbr;
}

/**
 * Resolve display offsets for a set of zones against the dates currently in
 * play (typically the capture dates of the selected photos).
 *
 * A zone only gets a label when every supplied date resolves to the *same*
 * offset in that zone. If the selection straddles a DST transition — or has no
 * dates at all — the zone maps to null and callers show a bare name. Showing
 * "UTC−7" for a selection that is half MST and half MDT would be a lie for one
 * half of it, and there is no honest single number to print.
 */
export function resolveZoneOffsets(
  zones: string[],
  dates: Array<{ date: string; time: string | null }>
): Map<string, ZoneOffsetLabel | null> {
  const result = new Map<string, ZoneOffsetLabel | null>();
  if (dates.length === 0) {
    for (const zone of zones) result.set(zone, null);
    return result;
  }

  for (const zone of zones) {
    // Consistency is judged on the numeric offset alone; the abbreviation
    // lookup is the expensive part, so it happens once per zone, after the loop.
    let offset: number | null = null;
    let consistent = true;

    for (const { date, time } of dates) {
      const current = cachedOffset(zone, date, time);
      if (current === null) {
        consistent = false;
        break;
      }
      if (offset === null) {
        offset = current;
      } else if (current !== offset) {
        consistent = false;
        break;
      }
    }

    result.set(
      zone,
      consistent && offset !== null
        ? {
            abbr: cachedAbbr(zone, offset, dates[0].date, dates[0].time),
            offset: formatOffsetLabel(offset),
          }
        : null
    );
  }

  return result;
}

/**
 * Today's local date, for resolving offsets on controls with no photo attached
 * (the global working timezone). Means the same zone can legitimately read
 * UTC−6 there and UTC−7 in the inspector when viewing a winter photo.
 */
export function todayDate(): { date: string; time: string | null } {
  return { date: DateTime.now().toFormat("yyyy-MM-dd"), time: null };
}

/** Distinct date+time pairs across photos, for feeding `resolveZoneOffsets`. */
export function distinctCaptureDates(
  photos: Array<{ currentMetadata: { captureDate: string | null; captureTime: string | null } }>
): Array<{ date: string; time: string | null }> {
  const seen = new Map<string, { date: string; time: string | null }>();
  for (const photo of photos) {
    const { captureDate, captureTime } = photo.currentMetadata;
    if (!captureDate) continue;
    const key = `${captureDate}T${captureTime ?? ""}`;
    if (!seen.has(key)) seen.set(key, { date: captureDate, time: captureTime });
  }
  return [...seen.values()];
}

/** The fields the stored offset is derived from, plus the offset itself. */
interface OffsetFields {
  captureDate: string | null;
  captureTime: string | null;
  timezone: string | null;
  utcOffset: string | null;
}

/**
 * Re-derive the stored offset for an edit, so it tracks date + time + zone no
 * matter which control produced the edit. Applied centrally by the session
 * reducer; nothing else needs to remember to set `utcOffset`.
 *
 * - An edit that touches none of the inputs is returned untouched.
 * - When a zone is in effect afterward, the offset is resolved at the
 *   resulting instant — null if there is no date yet to resolve against.
 * - Clearing the zone clears the offset, since nothing remains to derive from.
 * - With no zone before or after, a camera-recorded offset is left alone.
 */
export function withDerivedOffset<T extends object>(current: OffsetFields, changes: T): T {
  const touchesInput =
    "captureDate" in changes || "captureTime" in changes || "timezone" in changes;
  if (!touchesInput) return changes;
  const next: OffsetFields = { ...current, ...(changes as Partial<OffsetFields>) };
  if (!next.timezone) {
    return "timezone" in changes ? { ...changes, utcOffset: null } : changes;
  }
  return {
    ...changes,
    utcOffset: utcOffsetFor(next.captureDate, next.captureTime, next.timezone),
  };
}
