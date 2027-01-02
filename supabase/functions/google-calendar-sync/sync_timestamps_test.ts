import { timestampChanged } from "./sync_timestamps.ts";

Deno.test("detects a change one millisecond after the sync baseline", () => {
  if (!timestampChanged("2027-01-02T12:00:00.001Z", "2027-01-02T12:00:00.000Z")) {
    throw new Error("A one-millisecond change was missed.");
  }
});
Deno.test("does not report an unchanged timestamp as a change", () => {
  if (timestampChanged("2027-01-02T12:00:00.000Z", "2027-01-02T12:00:00.000Z")) {
    throw new Error("An unchanged timestamp was reported as changed.");
  }
});
Deno.test("does not report an older timestamp as a change", () => {
  if (timestampChanged("2027-01-01T12:00:00.000Z", "2027-01-02T12:00:00.000Z")) {
    throw new Error("An older timestamp was reported as changed.");
  }
});
Deno.test("treats a missing baseline as an unsynchronised change", () => {
  if (!timestampChanged("2027-01-02T12:00:00.000Z", null)) {
    throw new Error("A timestamp without a baseline was not detected.");
  }
});
Deno.test("ignores an invalid current timestamp", () => {
  if (timestampChanged("not-a-date", "2027-01-01T00:00:00.000Z")) {
    throw new Error("An invalid current timestamp was reported as changed.");
  }
});
