```mermaid
flowchart LR
    accTitle: Render pipeline
    accDescr: Markdown flows through the parser, sanitizer and filters to the page.
    A[Markdown] --> B[Parser] --> C[Sanitizer] --> D[Page]
```
