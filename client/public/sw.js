// Network only. Never intercept API calls, patient pages, booking URLs,
// private files or requests with query parameters. Never store HTML.
self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (
    request.method !== "GET" ||
    request.mode !== "navigate" ||
    request.url !== self.location.origin + "/"
  )
    return;
  event.respondWith(
    fetch(request).catch(
      () =>
        new Response(
          '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Connection needed</title><main><h1>Connection needed</h1><p>Connect to the clinic network and try again.</p><a href="/">Try again</a></main></html>',
          {
            status: 503,
            headers: {
              "Content-Type": "text/html; charset=UTF-8",
              "Cache-Control": "no-store",
              "Content-Security-Policy":
                "default-src \'none\'; frame-ancestors \'none\'; base-uri \'none\'; form-action \'none\'",
            },
          },
        ),
    ),
  );
});
