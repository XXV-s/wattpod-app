import { toCsv } from "./csv.ts";

Deno.test("joins sets into one table and escapes awkward text", () => {
  const got = toCsv({ a: [{ x: 1, t: 'say "hi", ok' }], b: [{ y: -2, t: "=SUM(A1)" }], c: [] });
  const want = '\uFEFFdataset,x,t,y\r\na,1,"say ""hi"", ok",\r\nb,,\'=SUM(A1),-2\r\n';
  if (got !== want) throw new Error(JSON.stringify(got));
});
