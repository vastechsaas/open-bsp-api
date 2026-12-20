import { assertEquals } from "jsr:@std/assert";
import { audioFileToEndpointAudio, mediaUploadForm } from "./payload.ts";

Deno.test("voice recordings retain their WhatsApp voice-note marker", () => {
  assertEquals(
    audioFileToEndpointAudio({
      uri: "media-id",
      mime_type: "audio/ogg; codecs=opus",
      size: 1024,
      voice: true,
    }),
    { id: "media-id", voice: true },
  );
});

Deno.test("ordinary audio remains a generic attachment", () => {
  assertEquals(
    audioFileToEndpointAudio({
      uri: "https://example.com/audio.mp3",
      mime_type: "audio/mpeg",
      size: 2048,
    }),
    { link: "https://example.com/audio.mp3" },
  );
});

Deno.test("production voice upload keeps filename and Opus MIME on the file part", async () => {
  const form = mediaUploadForm({
    type: "file",
    kind: "audio",
    file: {
      uri: "media/voice.ogg",
      mime_type: "audio/ogg; codecs=opus",
      size: 4,
      name: "recording.ogg",
      voice: true,
    },
  }, new Blob(["test"], { type: "audio/ogg" }));
  const file = form.get("file") as File;
  assertEquals(file.name, "recording.ogg");
  assertEquals(file.type, "audio/ogg; codecs=opus");
  assertEquals(await file.text(), "test");
  assertEquals(form.get("type"), "audio/ogg; codecs=opus");
});
