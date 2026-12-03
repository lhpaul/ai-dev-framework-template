// A screen with no page element, a dom_id and image screens.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "ghost",
  "frame": "desktop",
  "navigation": [
    {
      "label": "Screens",
      "items": [
        {
          "screen_id": "ghost"
        },
        {
          "screen_id": "custom"
        },
        {
          "screen_id": "picture"
        },
        {
          "screen_id": "no-export"
        }
      ]
    }
  ],
  "screens": [
    {
      "screen_id": "ghost",
      "kind": "html"
    },
    {
      "screen_id": "custom",
      "kind": "html",
      "dom_id": "custom-element"
    },
    {
      "screen_id": "picture",
      "kind": "image",
      "export": "../../../../../../../template/design-scaffold/design/mockups/example-app/exports/overview.svg"
    },
    {
      "screen_id": "no-export",
      "kind": "image"
    }
  ]
};
