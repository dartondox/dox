---
icon: lucide/ruler
---

# Vector search

Vector search lets the users of your app find things by meaning, not only by the exact words they type.

## What it does

A help center has an article with the title "Reset your password". A user searches for "I can't log in". The two texts share no words, so a normal search finds nothing. Vector search finds the article:

| Article | Distance |
|---|---|
| Reset your password | 0.42 |
| Change your email address | 0.61 |
| Update your payment card | 0.83 |

The distance tells how far the meaning of an article is from the search text. A smaller number is a better match. The numbers on this page are examples.

This works because an AI model can change a text into a list of numbers, called an **embedding** or a vector. Texts with a similar meaning get similar numbers.

## How it works

Your app saves the embedding of each article. For a search, it gets the embedding of the search text, and Postgres finds the articles with the closest numbers:

```mermaid
flowchart TB
  subgraph find [Search]
    direction TB
    b1[Search text] --> b2[Embedding API]
    b2 --> b3[List of numbers]
    b3 --> b4[(Postgres compares)]
    b4 --> b5[Closest articles]
  end
  subgraph save [Save an article]
    direction TB
    a1[Article text] --> a2[Embedding API]
    a2 --> a3[List of numbers]
    a3 --> a4[(Saved in Postgres)]
  end
```

Dox does the Postgres part. The embedding API is a service that you call, like the one of OpenAI.

## Set it up

### 1. Use Postgres with pgvector

Vector search needs Postgres with the **pgvector** extension. The `postgres` Docker image does not have pgvector. In the `docker-compose.yml` of your app, change one line:

```yaml title="docker-compose.yml"
  postgres:
    image: pgvector/pgvector:pg18 # was: postgres:18
```

Then start the database. The data of a `postgres:18` database stays. If your file has another Postgres version, keep its number, for example `pgvector/pgvector:pg17`:

```bash
docker compose up -d postgres
```

With no compose file, start the database with this command:

```bash
docker run -d --name my_app_db -p 5432:5432 \
  -e POSTGRES_DB=dox -e POSTGRES_PASSWORD=postgres \
  pgvector/pgvector:pg18
```

A new Dox app uses SQLite. To use Postgres, set these values:

```bash title=".env"
DB_CONNECTION=postgres
DB_HOST=localhost
DB_PORT=5432
DB_NAME=dox
DB_USERNAME=postgres
DB_PASSWORD=postgres
```

Then remove these two lines from `pubspec.yaml`, if they are there. They turn off the Postgres driver:

```yaml title="pubspec.yaml"
    dox_postgres_native:
      skip: true
```

If your app already uses Postgres, only the database needs a change. On a hosted database, turn on the pgvector extension in the settings of your provider.

### 2. Get an embedding

Dox does not make embeddings. Your app gets them from an embedding API. This example uses OpenAI, and it needs the HTTP client and an API key:

```bash
dart pub add dox_http_client
```

```bash title=".env"
OPENAI_API_KEY=sk-...
```

```dart title="lib/config/env.dart"
String get openaiApiKey; // OPENAI_API_KEY, required
```

Then add a service that sends a text and returns its embedding:

```dart title="lib/app/services/embedding.service.dart"
import 'dart:convert';

import 'package:dox_core/dox_core.dart';
import 'package:dox_http_client/dox_http_client.dart';
import 'package:my_app/config/env.dart';

final DoxHttpClient _client = DoxHttpClient();

@Inject()
class EmbeddingService {
  Future<List<double>> embed(String text) async {
    DoxHttpClientResponse res = await _client.post(
      Uri.parse('https://api.openai.com/v1/embeddings'),
      headers: <String, String>{
        'authorization': 'Bearer ${env.openaiApiKey}',
        'content-type': 'application/json',
      },
      body: jsonEncode(<String, String>{
        'model': 'text-embedding-3-small',
        'input': text,
      }),
    );
    if (res.statusCode != 200) {
      throw StateError('Embedding API: ${res.statusCode} ${res.body}');
    }
    Map<String, dynamic> json = await res.json();
    List<dynamic> numbers = json['data'][0]['embedding'];
    return <double>[for (num n in numbers) n.toDouble()];
  }
}
```

This model returns 1536 numbers for each text. You can use any embedding API. Use the same model to save and to search.

### 3. Add the model and the table

Make the model and its migration:

```bash
dox make:model Article -m
```

In the migration, turn on pgvector and add a vector column with an index. The number 1536 must be the number of items that your embedding model returns:

```dart title="db/migration/<date>_create_articles_table.dart"
// ignore_for_file: file_names
import 'package:dox_migration/dox_migration.dart';

class CreateArticlesTable extends Migration {
  @override
  Future<void> up(Schema schema) async {
    await schema.ensureVectorExtension();
    await schema.create('articles', (Table table) {
      table.id();
      table.string('title');
      table.vector('embedding', 1536).nullable();
      table.vectorIndex('embedding');
      table.timestamps();
    });
  }

  @override
  Future<void> down(Schema schema) async {
    await schema.dropIfExists('articles');
  }
}
```

In the model, add the two columns. `VectorCast()` reads the vector column as a `List<double>`, and `hidden` keeps the long list out of the JSON:

```dart title="lib/app/models/article/article.model.dart"
import 'package:dox_orm/dox_orm.dart';

part 'article.model.g.dart';

@DoxModel(table: 'articles')
class Article extends ArticleGenerator {
  @override
  List<String> get hidden => <String>['embedding'];

  @Column()
  String? title;

  @Column(cast: VectorCast())
  List<double>? embedding;
}
```

Run the migration:

```bash
dox migration:run
```

```text
Migrating: <date>_create_articles_table
Migrated: <date>_create_articles_table
```

### 4. Save articles with their embedding

Get the embedding of the text, and save it with the article:

```dart title="lib/app/http/controllers/article.controller.dart"
import 'package:dox_core/dox_core.dart';
import 'package:my_app/app/models/article/article.model.dart';
import 'package:my_app/app/services/embedding.service.dart';

@Inject()
class ArticleController {
  ArticleController(this.embeddings);

  final EmbeddingService embeddings;

  Future<Article> store(DoxRequest req) async {
    String title = req.input('title');
    Article article = Article()
      ..title = title
      ..embedding = await embeddings.embed(title);
    await article.save();
    return article;
  }
}
```

```dart title="lib/routes/api.dart"
Route.post('/articles', (ArticleController c) => c.store);
```

Start the app with `dox s`, which also runs the generator for the new classes. Then add some articles:

```bash
curl -X POST http://localhost:3000/api/articles \
  -H 'content-type: application/json' \
  -d '{"title": "Reset your password"}'
```

```json
{
  "id": 1,
  "title": "Reset your password",
  "created_at": "2026-12-22T09:00:00.000000Z",
  "updated_at": "2026-12-22T09:00:00.000000Z"
}
```

### 5. Search

Get the embedding of the search text. Then `orderByVectorDistance()` puts the closest articles first, and `limit()` sets how many you get. Add this method to the controller:

```dart title="lib/app/http/controllers/article.controller.dart"
Future<List<Article>> search(DoxRequest req) async {
  List<double> query = await embeddings.embed(req.input('q', ''));
  return Article()
      .orderByVectorDistance('embedding', query)
      .limit(3)
      .get();
}
```

```dart title="lib/routes/api.dart"
Route.get('/articles/search', (ArticleController c) => c.search);
```

Search for a text that is in no title:

```bash
curl -G http://localhost:3000/api/articles/search \
  --data-urlencode "q=I can't log in"
```

```text
[
  { "id": 1, "title": "Reset your password", ... },
  { "id": 2, "title": "Change your email address", ... },
  { "id": 3, "title": "Update your payment card", ... }
]
```

Always add `limit()`. Without it, Postgres does not use the index and the search is slow.

## Make it better

### Keep only close matches

A search always returns the closest articles, also when none of them is a good match. `whereVectorDistance()` keeps only the articles with a distance of at most `max`:

```dart
List<Article> articles = await Article()
    .whereVectorDistance('embedding', query, max: 0.6)
    .orderByVectorDistance('embedding', query)
    .limit(3)
    .get();
```

The right `max` is different for each embedding model. Look at the distances of your own data first.

### Show the distance

`selectVectorDistance()` adds the distance to each article. Read it from `originalMap`:

```dart
List<Article> articles = await Article()
    .selectVectorDistance('embedding', query)
    .orderByVectorDistance('embedding', query)
    .limit(3)
    .get();

return <Map<String, dynamic>>[
  for (Article article in articles)
    <String, dynamic>{
      'title': article.title,
      'distance': article.originalMap['distance'],
    },
];
```

```json
[
  { "title": "Reset your password", "distance": 0.42 },
  { "title": "Change your email address", "distance": 0.61 },
  { "title": "Update your payment card", "distance": 0.83 }
]
```

## Choose a distance

Most apps keep the default, cosine, and can skip this section.

| Distance | What it measures |
|---|---|
| `VectorDistance.cosine` | The angle between two vectors, from 0 to 2. The usual choice for text. |
| `VectorDistance.l2` | The straight line between two vectors. |
| `VectorDistance.innerProduct` | The negative inner product. The fastest one for vectors of length 1. |

Give the same distance to the index and to each query. If they are different, Postgres does not use the index:

```dart
table.vectorIndex('embedding', distance: VectorDistance.l2);

Article().orderByVectorDistance('embedding', query,
    distance: VectorDistance.l2);
```

## If something goes wrong

| Problem | Fix |
|---|---|
| `extension "vector" is not available` | The Postgres server has no pgvector. Do [step 1](#1-use-postgres-with-pgvector). |
| `vector columns need Postgres with pgvector` | The app uses SQLite or MySQL. Change it to Postgres. |
| `expected 1536 dimensions, not 3` | The embedding has another number of items than the column. Use the same number in `table.vector()`. |
| `vector column cannot have more than 2000 dimensions for hnsw index` | An index takes a maximum of 2000 numbers. Use an embedding model with fewer numbers. |
| `chunk() and lazy() can not be used with orderByVectorDistance()` | Use `limit()` and `get()`. |
| The search is slow | Add `limit()`, and use the same distance in the index and in the query. |
| You get fewer articles than `limit()` | `whereVectorDistance()` removes the articles that are too far. With other `where` conditions on a big table, the index can also stop too soon. In Postgres, run `ALTER DATABASE dox SET hnsw.max_scan_tuples = 100000;` and `ALTER DATABASE dox SET hnsw.scan_mem_multiplier = 4;` with the name of your database, then restart the app. Some searches become slower. If Postgres answers `permission denied to set parameter`, run `SELECT '[1]'::vector;` first in the same session. With pgvector older than 1.0, also set `hnsw.iterative_scan` to `strict_order`. |

## Next steps

- [Schema](schema.md): the other column types and indexes.
- [Query builder](query-builder.md): add `where` conditions to a search.
- [Attribute casts](model/casts.md): the other casts of a model.
