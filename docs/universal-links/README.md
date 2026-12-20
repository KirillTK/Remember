# Universal links for shared folders

Source for the static site that serves `https://kirilltk.github.io/remember/folder/<uuid>` (not shipped in the app).

1. Copy the contents of this folder (including the hidden `.well-known/` and `.nojekyll`) to the root of the
   `KirillTK/kirilltk.github.io` repository and enable GitHub Pages.
2. `remember/folder/index.html` is the fallback for people without the app. GitHub Pages serves the root
   `404.html` for any unknown `/remember/folder/<uuid>` path, so it has the same text.
3. Check: `curl -sI https://kirilltk.github.io/.well-known/apple-app-site-association` returns 200 with a JSON or
   octet-stream type, and `python3 -m json.tool .well-known/apple-app-site-association` validates.
4. Apple caches the file on its CDN (`https://app-site-association.cdn-apple.com/a/v1/kirilltk.github.io`), which
   can take hours.
5. The App Store link in the HTML pages is a placeholder until the app is published.
