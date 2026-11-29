```mermaid
architecture-beta
    group app(cloud)[Proofsheet]
    service ql(server)[Quick Look] in app
    service viewer(server)[Viewer] in app
    service kit(database)[RenderKit] in app
    ql:R --> L:kit
    viewer:L --> R:kit
```
