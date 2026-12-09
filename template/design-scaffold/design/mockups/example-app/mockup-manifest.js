// Example mockup of the design scaffold. Replace these screens with the
// product's own and rename this folder.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "home",
  "frame": "browser",
  "synced_at": "2026-11-30",
  "viewports": [
    { "id": "desktop", "label": "Desktop", "width": 1440, "height": 900 },
    { "id": "mobile", "label": "Mobile", "width": 393, "height": 852 }
  ],
  "navigation": [
    {
      "label": "Main",
      "items": [
        { "screen_id": "home" },
        { "screen_id": "sign-in" },
        { "screen_id": "overview-image", "label": "Overview (exported image)" }
      ]
    },
    {
      "label": "Account",
      "items": [
        {
          "screen_id": "account",
          "items": [{ "screen_id": "account-details" }]
        }
      ]
    }
  ],
  "screens": [
    {
      "screen_id": "home",
      "kind": "html",
      "title": "Home",
      "route": "/",
      "url": "https://example.test/"
    },
    {
      "screen_id": "sign-in",
      "kind": "html",
      "title": "Sign in",
      "route": "/sign-in",
      "url": "https://example.test/sign-in",
      "state_label": "Sign-in form",
      "states": [
        { "state_id": "empty", "initial": true },
        { "state_id": "filled" },
        {
          "state_id": "invalid",
          "label": "Validation error",
          "title": "Sign in: validation error"
        }
      ]
    },
    {
      "screen_id": "account",
      "kind": "html",
      "title": "Account",
      "route": "/account",
      "url": "https://example.test/account"
    },
    {
      "screen_id": "account-details",
      "kind": "html",
      "title": "Account details",
      "route": "/account/details",
      "url": "https://example.test/account/details"
    },
    {
      "screen_id": "account-edit",
      "kind": "html",
      "nav_screen": "account-details",
      "route": "/account/details/edit",
      "url": "https://example.test/account/details/edit"
    },
    {
      "screen_id": "overview-image",
      "kind": "image",
      "export": "exports/overview.svg",
      "title": "Overview"
    }
  ]
};
