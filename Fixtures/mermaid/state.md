```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Loading : open file
    Loading --> Rendered : renderComplete
    Loading --> Failed : timeout
    Rendered --> [*]
```
