```mermaid
erDiagram
    DOCUMENT ||--o{ HEADING : contains
    DOCUMENT ||--o{ DIAGRAM : contains
    HEADING { string text  int level }
    DIAGRAM { string type }
```
