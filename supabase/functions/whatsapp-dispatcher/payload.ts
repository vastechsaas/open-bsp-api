import type { FilePart, OutgoingAudio } from "../_shared/supabase.ts";

const VOICE_MIME_TYPE = "audio/ogg; codecs=opus";

export function mediaUploadForm(content: FilePart, file: Blob): FormData {
  let mimeType = content.file.mime_type;
  const form = new FormData();
  if (
    content.kind === "audio" && content.file.voice &&
    /^audio\/ogg\s*;\s*codecs\s*=\s*(?:opus|"opus")\s*$/i.test(mimeType)
  ) {
    mimeType = VOICE_MIME_TYPE;
    const name = content.file.name ?? "";
    const filename = /^[a-z0-9][a-z0-9_.-]{0,119}\.ogg$/i.test(name)
      ? name
      : "voice.ogg";
    // Preserve the existing production voice-note upload compatibility fix.
    form.append("file", new Blob([file], { type: mimeType }), filename);
  } else {
    if (mimeType.startsWith("text/")) {
      mimeType = "text/plain";
      file = new Blob([file], { type: mimeType });
    }
    form.append("file", file);
  }
  form.append("type", mimeType);
  form.append("messaging_product", "whatsapp");
  return form;
}

export function audioFileToEndpointAudio(
  file: FilePart["file"],
): OutgoingAudio["audio"] {
  const mediaReference = file.uri.startsWith("http://") ||
      file.uri.startsWith("https://")
    ? { link: file.uri }
    : { id: file.uri };

  return {
    ...mediaReference,
    ...(file.voice ? { voice: true } : {}),
  };
}
