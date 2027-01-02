import { KINDS, LIMITS, Refusal, type Body, type Json, type Kind, type Op } from "./protocol.ts";

type Check = (value: unknown) => Json;

const fail = (): never => {
  throw new Refusal("invalid");
};

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

const text = (max: number, min = 0): Check => (value) =>
  typeof value === "string" && value.length <= max && value.trim().length >= min ? value : fail();

const number = (min: number, max: number): Check => (value) =>
  typeof value === "number" && Number.isFinite(value) && value >= min && value <= max ? value : fail();

const integer = (min: number, max: number): Check => (value) =>
  Number.isSafeInteger(value) ? number(min, max)(value) : fail();

const oneOf = (...values: string[]): Check => (value) =>
  typeof value === "string" && values.includes(value) ? value : fail();

const flag: Check = (value) => (typeof value === "boolean" ? value : fail());

const list = (item: Check, max: number): Check => (value) =>
  Array.isArray(value) && value.length <= max ? value.map(item) : fail();

const matching = (pattern: RegExp): Check => (value) =>
  typeof value === "string" && pattern.test(value) ? value : fail();

const webAddress = (protocols: string[]): Check => (value) => {
  if (typeof value !== "string" || value.length > 2000) return fail();
  const url = URL.canParse(value) ? new URL(value) : fail();
  return protocols.includes(url.protocol) && !url.username && !url.password ? value : fail();
};

const optional = (check: Check): Check => (value) => (value === undefined || value === null ? null : check(value));

/** Keeps only the fields that are known. Those left empty are dropped. */
const shape = (fields: Record<string, Check>): Check => (value) => {
  if (!isObject(value)) return fail();
  const result: Body = {};
  for (const [name, check] of Object.entries(fields)) {
    const checked = check(value[name]);
    if (checked !== null) result[name] = checked;
  }
  return result;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const uuid = matching(UUID);
const chapter = number(-10, 1_000_000);
const time = integer(0, 8_640_000_000_000_000);

const title = shape({
  type: oneOf("Manga", "Novel", "Book"),
  title: text(500, 1),
  author: optional(text(500)),
  cover: optional(webAddress(["http:", "https:"])),
  // Longer than a number can hold exactly, so it travels as text
  sourceId: matching(/^-?\d{1,19}$/),
  url: text(2000),
});

const anchor = shape({
  chapterName: text(500),
  chapterNumber: chapter,
  progress: integer(0, 10_000_000),
  text: optional(
    shape({
      section: integer(0, 100_000),
      start: integer(0, 100_000_000),
      end: integer(0, 100_000_000),
      quote: text(1000),
    }),
  ),
  page: optional(shape({ index: integer(0, 100_000), x: optional(number(0, 1)), y: optional(number(0, 1)) })),
});

const BODIES: Record<Kind, Check> = {
  member: shape({ name: text(40, 1) }),
  share: shape({
    title,
    note: text(LIMITS.text),
    rating: optional(integer(1, 10)),
    recipients: optional(list(uuid, LIMITS.members)),
    tags: optional(list(text(30, 1), 10)),
    readUntil: optional(chapter),
    noteOpensAfterChapter: optional(chapter),
    sharedAt: time,
  }),
  reading: shape({
    title,
    status: oneOf("Interested", "Planned", "Reading", "Completed", "Dropped"),
    chapter: optional(chapter),
    percent: optional(integer(0, 100)),
    updatedAt: time,
  }),
  comment: shape({
    title,
    text: text(LIMITS.text, 1),
    parentId: optional(uuid),
    anchor: optional(anchor),
    opensAfterChapter: optional(chapter),
    opensAfterPercent: optional(integer(1, 100)),
    opensOn: optional(time),
    isTheory: optional(flag),
    link: optional(webAddress(["https:"])),
    mentions: optional(list(uuid, LIMITS.members)),
    writtenAt: time,
  }),
  reaction: shape({ target: uuid, reaction: oneOf("Love", "Laugh", "Wow", "Sad", "Fire", "Agree") }),
  resolved: shape({ target: uuid, isResolved: flag }),
  pin: shape({ title, isPinned: flag }),
};

/** Records there is only one of have an id that says so. Nobody can take the place of another member's. */
function checkId(kind: Kind, id: string, member: string) {
  const key = "[0-9a-f]{64}";
  const patterns: Record<Kind, RegExp> = {
    member: new RegExp(`^${member}$`),
    share: new RegExp(`^share/${member}/${key}$`),
    reading: new RegExp(`^reading/${member}/${key}$`),
    comment: UUID,
    reaction: new RegExp(`^reaction/${member}/${UUID.source.slice(1, -1)}$`),
    resolved: new RegExp(`^resolved/${UUID.source.slice(1, -1)}$`),
    pin: new RegExp(`^pin/${key}$`),
  };
  if (!patterns[kind].test(id)) fail();
}

export const checkName = (value: unknown): string => (text(40, 1)(value) as string).trim();
export const checkDevice = (value: unknown): string => (text(60, 1)(value) as string).trim();

/** @throws Refusal */
export function checkOp(value: unknown, member: string): Op {
  if (!isObject(value)) return fail();
  const op = uuid(value.op) as string;
  const type = oneOf("put", "delete")(value.type) as Op["type"];
  const kind = oneOf(...KINDS)(value.kind) as Kind;
  const id = text(200, 1)(value.id) as string;
  checkId(kind, id, member);
  if (type === "delete") return { op, type, kind, id };

  const body = BODIES[kind](value.body) as Body;
  if ((kind === "reaction" || kind === "resolved") && !id.endsWith(`/${body.target}`)) fail();
  const audience = value.audience === undefined ? undefined : (list(uuid, LIMITS.members)(value.audience) as string[]);
  if (audience && (kind !== "comment" || body.parentId)) fail();
  return { op, type, kind, id, rev: integer(0, 1e9)(value.rev ?? 0) as number, body, audience };
}
