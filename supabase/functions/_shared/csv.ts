type Row = Record<string, unknown>;

function cell(v: unknown): string {
  if (v === null || v === undefined) return "";
  let s = typeof v === "object" ? JSON.stringify(v) : String(v);
  // Stops a spreadsheet from running text that looks like a formula.
  if (typeof v === "string" && /^[=+\-@\t\r]/.test(s)) s = "'" + s;
  return /[",\r\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s;
}

/** One valid table: a `dataset` column says which record type each row is. */
export function toCsv(sets: Record<string, Row[]>): string {
  const columns: string[] = [];
  for (const rows of Object.values(sets)) {
    for (const k of Object.keys(rows[0] ?? {})) if (!columns.includes(k)) columns.push(k);
  }
  const lines = [["dataset", ...columns].join(",")];
  for (const [name, rows] of Object.entries(sets)) {
    for (const r of rows) lines.push([name, ...columns.map((c) => cell(r[c]))].join(","));
  }
  return "\uFEFF" + lines.join("\r\n") + "\r\n";
}
