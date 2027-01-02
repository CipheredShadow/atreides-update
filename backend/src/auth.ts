const encoder = new TextEncoder();

export async function hash(secret: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(secret));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** 256 random bits, which nobody can guess, so a fast hash is enough to keep them by. */
export function newToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

const LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

/** 100 random bits in letters that aren't mistaken for each other. */
export function newCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(20));
  return [...bytes].map((byte) => LETTERS[byte % LETTERS.length]).join("");
}

export const bearer = (request: Request): string | null =>
  request.headers.get("Authorization")?.match(/^Bearer ([\w-]{43})$/)?.[1] ?? null;

