# Getting started

## Install

```sh
brew install atlas
atlas --version
```

## Get an API key

Create an API key in the dashboard and keep it out of source control:

```sh
export ATLAS_API_KEY="your-key"
```

## First request

```sh
curl -H "Authorization: Bearer $ATLAS_API_KEY" \
  "https://api.atlas.example/v3/geocode?q=Lisbon"
```

The response is JSON with the best match first. Next: [Configuration](guide/configuration.md).
