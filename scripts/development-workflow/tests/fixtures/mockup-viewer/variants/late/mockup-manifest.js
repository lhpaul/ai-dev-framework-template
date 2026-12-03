// A product that starts only when asked.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "one",
  "frame": "desktop",
  "navigation": [
    {
      "label": "Screens",
      "items": [
        {
          "screen_id": "one"
        },
        {
          "screen_id": "redirect"
        },
        {
          "screen_id": "idle"
        },
        {
          "screen_id": "target"
        },
        {
          "screen_id": "boom"
        }
      ]
    }
  ],
  "screens": [
    {
      "screen_id": "one",
      "kind": "html",
      "states": [
        {
          "state_id": "a",
          "initial": true
        },
        {
          "state_id": "b"
        }
      ]
    },
    {
      "screen_id": "redirect",
      "kind": "html"
    },
    {
      "screen_id": "idle",
      "kind": "html"
    },
    {
      "screen_id": "target",
      "kind": "html"
    },
    {
      "screen_id": "boom",
      "kind": "html"
    }
  ]
};
