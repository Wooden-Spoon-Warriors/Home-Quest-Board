import { assertEquals } from "jsr:@std/assert@1";
import { hasTimestampChanged } from "./sync_change_detection.ts";

Deno.test("does not treat an unchanged sync timestamp as a local edit", () => {
  assertEquals(hasTimestampChanged("2027-01-02T12:00:00.000Z", "2027-01-02T12:00:00.000Z"), false);
});

Deno.test("detects a change one millisecond after the last sync", () => {
  assertEquals(hasTimestampChanged("2027-01-02T12:00:00.001Z", "2027-01-02T12:00:00.000Z"), true);
});

Deno.test("detects a local change after the sync marker", () => {
  assertEquals(hasTimestampChanged("2027-01-02T12:00:01.000Z", "2027-01-02T12:00:00.000Z"), true);
});

Deno.test("treats a missing baseline as an unsynced record", () => {
  assertEquals(hasTimestampChanged("2027-01-02T12:00:00.000Z", null), true);
});

Deno.test("ignores missing or invalid candidate timestamps", () => {
  assertEquals(hasTimestampChanged(null, "2027-01-02T12:00:00.000Z"), false);
  assertEquals(hasTimestampChanged("not-a-date", null), false);
});
