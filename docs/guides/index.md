# Guides

Each guide solves one job from start to end: you copy the files, run the commands and check the result.

To know more about one part, follow the links to the reference pages.

| Guide | What you get |
| --- | --- |
| [File upload](file-upload.md) | Accept an image, check its size and type, save it, return its URL. |
| [Pagination](pagination.md) | A list route with `page` and `per_page`, and the JSON shape it returns. |
| [JWT authentication](jwt-auth.md) | Register, log in, protect routes, read the user, log out. |
| [Custom errors](custom-errors.md) | Your own exception classes, one JSON shape for every error, logging. |
| [Background work](background-work.md) | Run work after the response, on another thread, in a queue job, or on a schedule. |
| [Static files and SPA](static-files.md) | Serve a folder or a single page app, with cache headers. |
| [CORS for a browser front-end](cors-for-spa.md) | The CORS setup that works with a React, Vue or Flutter web app. |
| [Environments](environments.md) | Dev, staging and production config, `.env` files, secrets and `APP_KEY`. |
| [Testing with a database](testing-with-database.md) | Tests on SQLite or a test Postgres, with migrations and cleanup. |
| [Share code with Flutter](share-code-with-flutter.md) | One DTO package that the server and the Flutter app both use to check input. |
| [API docs with OpenAPI](api-docs-with-openapi.md) | A docs page for your API, made from your routes, DTOs and models. |
| [Docker](docker.md) | A small production image, Postgres in Docker Compose, env and a health check. |
| [Deploy to a Linux server](deploy-vps.md) | Your own server with systemd, and Caddy in front for HTTPS. |
| [Deploy to Fly.io](deploy-fly.md) | Fly.io from your `Dockerfile`, with SQLite on a volume or with Postgres. |
| [Deploy to Google Cloud Run](deploy-cloud-run.md) | Cloud Run from your `Dockerfile`, with Cloud SQL and Secret Manager. |

## The example apps

Most guides use the app that `dox create my_app` makes, so the package name is `my_app`. Change it to your own package name in the imports.

The OpenAPI guide and the deploy guides use the blog API of the [tutorial](../tutorial/01-create-project.md). Its package name is `blog`.

All the code is on GitHub:

- the app guides: [examples/guides](https://github.com/dartondox/dox/tree/main/examples/guides)
- the blog API: [examples/blog-api](https://github.com/dartondox/dox/tree/main/examples/blog-api)

CI builds both apps and runs their tests on every push, so the code on these pages keeps working.

## Next steps

- [Tutorial](../tutorial/index.md): build the blog API step by step.
- [Cheat sheet](../reference/cheat-sheet.md): the code you use each day.
- [Troubleshooting](../reference/troubleshooting.md): known problems and their fixes.
