// No viewports, no sync date, no initial state on screen one.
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
          "screen_id": "two"
        },
        {
          "screen_id": "three"
        }
      ]
    }
  ],
  "screens": [
    {
      "screen_id": "one",
      "kind": "html",
      "title": "First screen",
      "states": [
        {
          "state_id": "a"
        },
        {
          "state_id": "b"
        }
      ]
    },
    {
      "screen_id": "two",
      "kind": "html"
    },
    {
      "screen_id": "three",
      "kind": "html",
      "states": [
        {
          "state_id": "only",
          "initial": true
        }
      ]
    }
  ]
};
