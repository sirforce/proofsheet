# API reference

All endpoints need an API key in the `Authorization` header.

## Geocode

`GET /v3/geocode?q=<text>` returns places that match the text.

## Reverse

`GET /v3/reverse?lat=<lat>&lon=<lon>` returns the nearest address.

## Batch

`POST /v3/batch` takes up to 100 queries in one request.
