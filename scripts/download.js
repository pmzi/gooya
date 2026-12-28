import metadata from "../build/installer.json";
// Each static asset must be under 25 MiB. Stream both parts as one attachment.
export default {
  async fetch(request, env) {
    const name = "Gooya-0.1.0.dmg";
    if (new URL(request.url).pathname !== "/gooya/download/" + name) {
      return env.ASSETS.fetch(request);
    }
    if (!["GET", "HEAD"].includes(request.method)) {
      return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
    }
    const parts = await Promise.all(["aa", "ab"].map(suffix =>
      env.ASSETS.fetch(new URL("/parts/" + name + "." + suffix, request.url))
    ));
    if (parts.some(part => part.status !== 200 || !part.body)) {
      return new Response("Installer unavailable", { status: 503 });
    }
    const size = metadata.size;
    const headers = {
      "Content-Type": "application/octet-stream",
      "Content-Disposition": 'attachment; filename="' + name + '"',
      "Content-Length": String(size),
      "Cache-Control": "public, max-age=86400"
    };
    if (request.method === "HEAD") return new Response(null, { headers });
    const { readable, writable } = new FixedLengthStream(size);
    parts[0].body.pipeTo(writable, { preventClose: true })
      .then(() => parts[1].body.pipeTo(writable))
      .catch(error => console.error(error));
    return new Response(readable, { headers });
  }
};
