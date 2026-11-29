```mermaid
requirementDiagram
    requirement offline {
    id: 1
    text: Render without network
    risk: low
    verifymethod: test
    }
    element renderer {
    type: framework
    }
    renderer - satisfies -> offline
```
