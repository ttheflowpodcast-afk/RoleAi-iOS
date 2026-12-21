# RoleAI website

A static multilingual landing page for RoleAi-iOS. Localized pages are pre-rendered, have an English default and an RTL Arabic variant, and share site.css and site.js. The demo is a deterministic illustration; it records no audio and calls no inference service. The site ships no model weights, IPA, tracking or cookies. Audio conversion and model availability are documented in the iOS repository.

Run locally: `python3 -m http.server 8000 --directory public`.
Netlify: base `Website` when deploying from the iOS repository; publish `public`; no build command. The selected source branch can be deployed without modifying main. Public web URLs can be changed in canonical tags, alternate links, robots.txt and sitemap.xml if the site is renamed. Model sizing refers to the repository’s documented archives before compression.
