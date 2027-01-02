/** What the app and the server say to each other. docs/circle/SYNC_PROTOCOL.md explains it. */

export const PROTOCOL = 1;

export const LIMITS = {
  members: 5,
  messageBytes: 64 * 1024,
  opsPerMessage: 50,
  recordsPerMessage: 200,
  text: 4000,
  inviteDays: 7,
  /** Enough for a long list of changes made offline, refilled by the second. */
  opBurst: 300,
  opsPerSecond: 5,
  failedKeys: 10,
  failedKeyMinutes: 10,
} as const;

export const KINDS = ["member", "share", "reading", "comment", "reaction", "resolved", "pin"] as const;
export type Kind = (typeof KINDS)[number];

export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type Body = { [key: string]: Json };

export interface Op {
  /** Chosen by the app. Sending it again never does it twice. */
  op: string;
  type: "put" | "delete";
  kind: Kind;
  id: string;
  /** The version that was changed. Only looked at for comments. */
  rev?: number;
  body?: Body;
  /** Ids of the only members who may see a comment, next to its author. */
  audience?: string[];
}

export interface RecordView {
  kind: Kind;
  id: string;
  author: string;
  rev: number;
  seq: number;
  at: number;
  deleted?: true;
  /** Its words are held back until the date in its body. */
  closed?: true;
  audience?: string[];
  body?: Body;
}

export type OpResult =
  | { op: string; ok: true; rev: number; seq: number }
  | { op: string; ok: false; code: ErrorCode };

export type ErrorCode =
  | "invalid"
  | "forbidden"
  | "missing"
  | "conflict"
  | "too_large"
  | "rate_limited"
  | "unavailable"
  | "storage_full"
  | "unauthorized"
  | "version"
  | "circle_full"
  | "code_invalid"
  | "already_set_up";

export type ServerMessage =
  | { t: "ready"; v: number; epoch: string; me: string; now: number; reset: boolean }
  | { t: "records"; records: RecordView[]; cursor: number }
  | { t: "synced"; cursor: number }
  | { t: "ack"; results: OpResult[] }
  | { t: "error"; code: ErrorCode; retryAfter?: number };

export class Refusal extends Error {
  readonly code: ErrorCode;
  constructor(code: ErrorCode) {
    super(code);
    this.code = code;
  }
}
