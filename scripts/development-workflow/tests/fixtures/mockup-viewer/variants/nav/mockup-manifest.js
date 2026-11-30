// Two entries cite one screen, and one screen no entry cites.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "first",
  "frame": "desktop",
  "navigation": [
    {
      "label": "Screens",
      "items": [
        {
          "screen_id": "first",
          "label": "First group parent",
          "items": [
            {
              "screen_id": "shared"
            }
          ]
        },
        {
          "screen_id": "second",
          "items": [
            {
              "screen_id": "middle",
              "items": [
                {
                  "screen_id": "shared"
                }
              ]
            }
          ]
        },
        {
          "screen_id": "dangling"
        }
      ]
    }
  ],
  "screens": [
    {
      "screen_id": "first",
      "kind": "html",
      "title": "First"
    },
    {
      "screen_id": "second",
      "kind": "html"
    },
    {
      "screen_id": "middle",
      "kind": "html"
    },
    {
      "screen_id": "shared",
      "kind": "html"
    },
    {
      "screen_id": "uncited",
      "kind": "html"
    },
    {
      "screen_id": "dangling",
      "kind": "html",
      "nav_screen": "nowhere"
    }
  ]
};
