---
icon: lucide/hard-drive
---

# File Storage

`Storage()` saves and reads files on a disk: a local folder, AWS S3 (and R2, MinIO, Spaces), Azure Blob Storage, or memory.

All disks have the same methods. So you can use a local folder in development and S3 or Azure in production, with the same code. Storage is in the `dox_storage` package. You can also use it [without Dox](#without-dox).

```dart
import 'package:dox_storage/dox_storage.dart';

Route.post('/avatar', (DoxRequest req) async {
  RequestFile file = req.input('avatar');
  String path = await Storage().putFile('avatars', file);
  return <String, String>{'path': path}; // /avatars/<uuid>.png
});
```

## Setup

In a project that has no storage config, run this command:

```bash
dox add storage
```

Add `--disk=s3` or `--disk=azure` to also add the `.env` keys of that disk and their getters. Fill in the keys, then set `STORAGE_DISK` to the name of the disk.

The command does not change a `lib/config/storage.dart` that is already there, as in a new project. Then add the disk to the file yourself. See [S3](#s3) or [Azure Blob Storage](#azure-blob-storage).

### Configuration

The disks are in `lib/config/storage.dart`. `STORAGE_DISK` in `.env` selects the default disk, and the default is `local`:

```dart title="lib/config/storage.dart"
import 'package:dox_storage/dox_storage.dart';
import 'package:my_app/config/env.dart';

StorageConfig storageConfig = StorageConfig(
  defaultDisk: env.storageDisk,
  disks: <String, Map<String, dynamic>>{
    'local': <String, dynamic>{'driver': 'local', 'root': 'storage/app'},
    'memory': <String, dynamic>{'driver': 'memory'},
  },
);
```

Each disk is a map with a `driver` key and the options of that driver:

| Driver | Use for | Options |
| --- | --- | --- |
| local | a folder on the server | [Local disk](#local-disk) |
| s3 | AWS S3, Cloudflare R2, MinIO, DigitalOcean Spaces, GCS | [S3](#s3) |
| azure | Azure Blob Storage, Azurite | [Azure Blob Storage](#azure-blob-storage) |
| memory | tests | [Memory disk](#memory-disk) |

The provider in `lib/providers/` sets up the disks:

```dart title="lib/providers/storage_provider.dart"
import 'package:dox_storage/dox_storage.dart';
import 'package:my_app/config/storage.dart';

class AppStorageProvider extends StorageProvider {
  AppStorageProvider() : super(storageConfig);
}
```

## Using another disk

`Storage()` uses the default disk. Use `disk` to select another one:

```dart
await Storage().disk('s3').put('reports/2026.pdf', bytes, exact: true);
```

## Storing files

`putFile` saves a file in a folder with a new uuid name, and returns the path. It takes a `RequestFile` or bytes. For bytes, give `extension:`, or Dox finds it from the bytes:

```dart
// returns '/images/<uuid>.png'
String path = await Storage().putFile('images', file); // a RequestFile
Uint8List bytes = Uint8List.fromList(<int>[1, 2, 3]);
String path2 =
    await Storage().putFile('images', bytes, extension: 'png');
String path3 =
    await Storage().put('images', bytes, extension: 'png'); // like putFile
```

For a `RequestFile`, the type that Dox finds in the bytes wins over the file name. So Dox saves a png sent as `a.html` as `.png`.

### Storing with your own name

`putFileAs` uses your file name. It replaces an old file with that name:

```dart
String path4 = await Storage().putFileAs('avatars', file, 'user-1.png');
```

Do not use the file name from the client, because the name is used as it is.

### Storing at an exact path

`put` with `exact: true` writes to an exact path. It takes a string, a `List<int>` or a `Stream<List<int>>`:

```dart
await Storage().put('notes/a.txt', 'hello', exact: true);
```

### Storing uploaded files

An uploaded file can store itself. `store` works like `putFile`, and `storeAs` works like `putFileAs`:

```dart
RequestFile file = req.input('image');
String path = await file.store('images');
String onS3 = await file.store('images', disk: 's3');
String avatar = await file.storeAs('avatars', 'user-1.png');
```

`putRequestFile` and `putRequestFileAs` on `Storage()` do the same:

```dart
String path = await Storage().putRequestFile('images', file);
String avatar =
    await Storage().putRequestFileAs('avatars', 'user-1.png', file);
```

### Prepending and appending

Add text to the end or the start of a file. A missing file is made:

```dart
await Storage().append('logs/app.log', 'new line');
await Storage().prepend('logs/app.log', 'first line');
```

A new line goes between the old and the new text. Change it with `separator:`. Two writers at the same time can lose a write.

## Retrieving files

`get` gives the bytes of a file, or null when the file is missing:

```dart
Uint8List? found = await Storage().get(path);
```

### Checking if a file exists

`exists` checks for a file. `missing` is the opposite:

```dart
bool exists = await Storage().exists(path);
bool gone = await Storage().missing(path);
```

### File metadata

`size` gives the size in bytes, and `lastModified` gives the time of the last change. Both throw `FileNotFoundException` when the file is missing:

```dart
int size = await Storage().size(path);
DateTime changed = await Storage().lastModified(path);
```

## Downloading files

`stream` shows a file in the browser, and `download` makes the browser save it. A missing file answers 404:

```dart
Route.get('/photo', (DoxRequest req) {
  return Storage().stream(req.input('path'));
});

Route.get('/report', (DoxRequest req) {
  return Storage().disk('s3').download('reports/2024.pdf');
});
```

`download` uses the last part of the path as the file name. Give `name:` to use another name:

```dart
Route.get('/invoice', (DoxRequest req) {
  return Storage().download('invoices/42.pdf', name: 'Invoice 42.pdf');
});
```

To add headers, put the download in a `response()`:

```dart
Route.get('/invoice', (DoxRequest req) async {
  DownloadableFile file = await Storage().download('invoices/42.pdf');
  return response(file).header('Cache-Control', 'no-store');
});
```

## File URLs

`url` gives the URL of a file. On a local disk with no `url` option, it gives `/storage/<path>`:

```dart
String url = await Storage().url(path);
```

Dox serves that URL only with `Storage.route('storage', signed: false)`. See [Serving local files](#serving-local-files).

### Signed URLs

A signed URL opens a file for a short time, like a private invoice. The default time is 30 minutes. `temporaryUrl` is the same as `signedUrl`:

```dart
String signed =
    await Storage().signedUrl(path, expiresIn: Duration(minutes: 10));
String same = await Storage().temporaryUrl(path);
```

On a local disk, `signedUrl` needs the disk `url` option: the full URL of the route, like `https://app.test/files`.

### Serving local files

`Storage.route` adds a route that serves the files of a disk:

```dart title="lib/routes/web.dart"
Storage.route('files');                  // GET /files/{key*}, signed only
Storage.route('public', signed: false);  // any file of the disk
Storage.route('docs', disk: 'memory', signed: false); // another disk
Storage.route('uploads', download: true); // every file is a download
```

A signed URL of the `files` route looks like this:

```dart
String url = await Storage().signedUrl('invoices/1.pdf');
// https://app.test/files/invoices/1.pdf?expires=...&signature=...
```

A missing, wrong or expired signature answers 403. Signed routes work only on a local disk. An html, svg, xml or javascript file is always sent as a download in a sandbox, so its script cannot run on your site.

## Copying and moving files

`copy` and `move` replace an old file at the new path. A missing source file answers 404:

```dart
await Storage().copy('notes/a.txt', 'backup/a.txt');
await Storage().move('backup/a.txt', 'old/a.txt');
```

## Deleting files

Delete a file with `delete`. A missing file is not an error:

```dart
await Storage().delete(path);
```

## Directories

### Listing files

`files` gives the files in a folder, `allFiles` also gives the files in sub-folders, and `directories` gives the sub-folders. Each path starts with `/`:

```dart
List<String> files = await Storage().files('images');
List<String> all = await Storage().allFiles('images');
List<String> folders = await Storage().directories('images');
```

### Checking a folder

`directoryExists` checks for a folder. On S3, Azure and memory disks, a folder exists when a file is in it. On S3 and Azure, a folder marker, like `images/`, also counts:

```dart
bool folder = await Storage().directoryExists('images');
```

### Making a folder

`makeDirectory` makes a folder on a local disk. On other disks, it does nothing:

```dart
await Storage().makeDirectory('reports');
```

### Deleting a folder

`deleteDirectory` deletes a folder and all files in it. The root (`''` or `/`) throws `InvalidKeyException`:

```dart
await Storage().deleteDirectory('old');
```

To empty a full disk, use [`deleteAll`](#deleting-many-files).

## File visibility

A file is public or private. Use `setVisibility` and `getVisibility`:

```dart
await Storage().setVisibility(path, Visibility.private);
Visibility visibility = await Storage().getVisibility(path);
```

Each driver does this in its own way. See [Local disk](#visibility-on-a-local-disk), [S3](#s3-differences) and [Azure](#azure-differences).

## The disk API

For more control, get a `Disk` with `use`. With no name, you get the default disk:

```dart
Disk disk = Storage().use('s3');
```

A `Disk` has the methods of `Storage()` that read, change and list files, and the methods of this section. There are two differences. A `Disk` key has no `/` at the start: a key like `/a.txt` throws `InvalidKeyException`. `get` throws `FileNotFoundException` when the file is missing. The URL method of a `Disk` is `getUrl(key)`.

### Write options

`put` on a `Disk` writes to the exact key. `WriteOptions` sets the content type and the visibility. `copy` and `move` also take `options:`:

```dart
await disk.put('a.json', '{}',
    options: WriteOptions(
        contentType: 'application/json', visibility: Visibility.public));
```

### Storing big files

`putStream` writes a stream, so the file is not loaded into memory. On S3, use it for files over 5 GiB:

```dart
await disk.putStream('videos/big.mp4', File('big.mp4').openRead());
```

### Reading text and streams

`getString` reads a file as text. For a big file, use `getStream`. Both throw `FileNotFoundException` when the file is missing:

```dart
String text = await disk.getString('notes/a.txt');

Stream<List<int>> stream = await disk.getStream('videos/big.mp4');
```

`getStreamWithMetaData` gives the stream and the metadata together:

```dart
ObjectStream file = await disk.getStreamWithMetaData('videos/big.mp4');
// file.stream, file.metaData
```

### All metadata in one call

`getMetaData` gives the size, content type, last change time and etag:

```dart
ObjectMetaData meta = await disk.getMetaData('avatars/1.png');
```

### Deleting many files

`deleteAll` removes all files under a prefix. With `''` or no argument, it empties the disk:

```dart
await disk.deleteAll('avatars');
```

### Listing page by page

For a big folder, read one page at a time with `listAll`:

```dart
ListResult page = await disk.listAll('avatars',
    ListOptions(recursive: true, limit: 100));
// next page: ListOptions(paginationToken: page.paginationToken)
```

### Signed URL options

`getSignedUrl` takes `SignedUrlOptions`. `expiresIn` is 30 minutes by default. `contentDisposition` sets the header of the download:

```dart
String signed = await disk.getSignedUrl('avatars/1.png',
    options: SignedUrlOptions(expiresIn: Duration(minutes: 10)));
```

### Signed upload URLs

On S3 and Azure, the browser can upload a file directly to the bucket or container with a signed upload URL. A local disk throws `UnsupportedOperationException`:

```dart
String upload = await disk.getSignedUploadUrl('avatars/2.png',
    options: SignedUrlOptions(contentType: 'image/png'));
```

On Azure, the client must send one more header. See [Azure differences](#azure-differences).

## Drivers {#disk-options}

### Local disk

The local disk saves files in the `root` folder on the server:

```dart
'local': <String, dynamic>{
  'driver': 'local',
  'root': 'storage/app',
  'url': 'https://app.test/files',
},
```

| Option | Default | What it does |
| --- | --- | --- |
| `root` | `storage` | the folder of the files |
| `url` | none | the base of the URLs, like `https://app.test/files`. `signedUrl` needs it |
| `app_key` | a key made from `APP_KEY` | the key that signs the URLs |
| `visibility` | public | public or private |
| `atomic_writes` | false | see [Atomic writes](#atomic-writes) |
| `permissions` | off | see [Visibility on a local disk](#visibility-on-a-local-disk) |

Keep `root` apart from `storage/cache`, so an unsigned file route can not serve cache entries.

#### Atomic writes

A local disk writes a file in place. With `atomic_writes`, it writes a temp file and renames it, so a failed upload never leaves a partial file:

```dart
'local': <String, dynamic>{
  'driver': 'local',
  'root': 'storage/app',
  'atomic_writes': true,
},
```

The rename makes a new file, so the file gets the default mode and owner.

#### Visibility on a local disk

By default, `setVisibility` does nothing on a local disk, and `getVisibility` gives the disk `visibility`. Add `'permissions': true` to use file modes:

```dart
'local': <String, dynamic>{
  'driver': 'local',
  'root': 'storage/app',
  'permissions': true,
},
```

The modes are: public file `0644`, private file `0600`, public folder `0755`, private folder `0700`. On Windows, `permissions` does nothing.

#### Custom file modes

Give `permissions` a map with a `file` and a `dir` key. Dart has no octal numbers, so write the modes in hex: `0x1a0` is `0640`:

```dart
'private': <String, dynamic>{
  'driver': 'local',
  'root': 'storage-private',
  'visibility': 'private',
  'permissions': <String, dynamic>{
    'file': <String, int>{'public': 0x1a4, 'private': 0x1a0},
    'dir': <String, int>{'public': 0x1ed, 'private': 0x1e8},
  },
},
```

A mode that you do not give keeps its default.

### S3

`dox add storage --disk=s3` adds the `AWS_*` keys and their getters. If `lib/config/storage.dart` is already there, add this disk to it yourself. The disk is active only when `AWS_BUCKET` is set:

```dart title="lib/config/storage.dart"
    /// only when AWS_BUCKET is set
    if (env.awsBucket != null)
      's3': <String, dynamic>{
        'driver': 's3',
        'bucket': env.awsBucket,
        'region': env.awsDefaultRegion,
        'key': env.awsAccessKeyId,
        'secret': env.awsSecretAccessKey,
        'endpoint': env.awsEndpoint, // R2, MinIO, Spaces
      },
```

| Option | `.env` key | Default | What it does |
| --- | --- | --- | --- |
| `bucket` | `AWS_BUCKET` | required | the bucket name |
| `region` | `AWS_DEFAULT_REGION` | `us-east-1` | the region |
| `key` | `AWS_ACCESS_KEY_ID` | required | the access key id |
| `secret` | `AWS_SECRET_ACCESS_KEY` | required | the secret access key |
| `endpoint` | `AWS_ENDPOINT` | none | a custom endpoint, for R2, MinIO or Spaces |
| `token` | - | none | the session token |
| `path_style` | - | false | use path style URLs, for MinIO |
| `url` | - | none | the base of the public URLs, like a CDN |
| `visibility` | - | private | public or private |
| `acl` | - | true | false when the service has no ACLs |
| `batch_delete` | - | true | false when the service has no batch delete |
| `unsigned_payload` | - | false | true saves CPU on big uploads. The signature then does not cover the body, so use it only over HTTPS |

Without `bucket`, `key` or `secret`, the app stops at start with an ArgumentError.

#### Cloudflare R2

R2 does not take ACL headers, so set `acl` to false:

```dart
'r2': <String, dynamic>{
  'driver': 's3',
  'bucket': 'my-bucket',
  'region': 'auto',
  'endpoint': 'https://<account-id>.r2.cloudflarestorage.com',
  'key': '...',
  'secret': '...',
  'acl': false,
},
```

#### MinIO

MinIO needs path style URLs:

```dart
'minio': <String, dynamic>{
  'driver': 's3',
  'bucket': 'my-bucket',
  'region': 'us-east-1',
  'endpoint': 'http://localhost:9000',
  'path_style': true,
  'key': 'minioadmin',
  'secret': 'minioadmin',
},
```

#### DigitalOcean Spaces

Put the region of your space in `region` and in the endpoint:

```dart
'spaces': <String, dynamic>{
  'driver': 's3',
  'bucket': 'my-space',
  'region': 'nyc3',
  'endpoint': 'https://nyc3.digitaloceanspaces.com',
  'key': '...',
  'secret': '...',
},
```

#### Google Cloud Storage

GCS does not take ACL headers or the S3 batch delete call:

```dart
'gcs': <String, dynamic>{
  'driver': 's3',
  'bucket': 'my-bucket',
  'region': 'auto',
  'endpoint': 'https://storage.googleapis.com',
  'key': 'GOOG...',
  'secret': '...',
  'acl': false,
  'batch_delete': false,
},
```

#### What is different on S3 {#s3-differences}

- `put` and `copy` have a limit of 5 GiB. `putStream` uses a multipart upload with parts of 8 MiB, up to about 78 GiB.
- A signed URL can be valid for 7 days at most.
- `setVisibility` sets the ACL. With `'acl': false`, it does nothing, and `getVisibility` gives the disk `visibility`.

### Azure Blob Storage

The azure disk saves each file as a block blob in one container. `dox add storage --disk=azure` adds the `AZURE_STORAGE_*` keys and their getters. If `lib/config/storage.dart` is already there, add this disk to it yourself. The disk is active only when `AZURE_STORAGE_CONTAINER` is set:

```dart title="lib/config/storage.dart"
    /// only when AZURE_STORAGE_CONTAINER is set
    if (env.azureStorageContainer != null)
      'azure': <String, dynamic>{
        'driver': 'azure',
        'account': env.azureStorageAccount,
        'key': env.azureStorageKey,
        'container': env.azureStorageContainer,
        'endpoint': env.azureStorageEndpoint, // Azurite, custom domain
        'url': env.azureStorageUrl,
      },
```

| Option | `.env` key | What it does |
| --- | --- | --- |
| `account` | `AZURE_STORAGE_ACCOUNT` | The name of the storage account. Required. |
| `key` | `AZURE_STORAGE_KEY` | The base64 account key from the Azure portal. Required. |
| `container` | `AZURE_STORAGE_CONTAINER` | The blob container. Required. |
| `endpoint` | `AZURE_STORAGE_ENDPOINT` | The URL of the blob service, without the container. The default is `https://<account>.blob.core.windows.net`. |
| `url` | `AZURE_STORAGE_URL` | The base of the URLs that `url` returns, for example a CDN. The default is the container URL. |

The driver does not create the container. Create the container before you use the disk. Without `account`, `key` or `container`, the app stops at start with an ArgumentError.

#### Azurite

Azurite is the Azure Storage emulator. Use it for local development, so you do not need an Azure account. Start it with Docker:

```bash
docker run -d --rm --name dox-storage-azurite -p 10000:10000 \
  mcr.microsoft.com/azure-storage/azurite:3.38.0 \
  azurite-blob --blobHost 0.0.0.0 --skipApiVersionCheck --loose
```

Then point the azure disk to Azurite. `devstoreaccount1` is the default account of Azurite. Its key is in the Azurite documentation:

```ini title=".env"
STORAGE_DISK=azure
AZURE_STORAGE_ACCOUNT=devstoreaccount1
AZURE_STORAGE_KEY=<the Azurite account key>
AZURE_STORAGE_CONTAINER=files
AZURE_STORAGE_ENDPOINT=http://127.0.0.1:10000/devstoreaccount1
```

Azurite starts with no containers. Create the `files` container before you use the disk, for example with Azure Storage Explorer or the Azure CLI.

#### What is different on Azure {#azure-differences}

- Azure sets public access for each container, not for each file. `getVisibility` gives the level of the container. `setVisibility` throws `UnsupportedOperationException`, and the `visibility` of `WriteOptions` does nothing.
- `copy` keeps the content type of the source, unless you set `contentType` in `WriteOptions`.
- Azure can leave a copy pending. Then the driver waits up to 5 minutes, stops the copy and throws `DriverException`.
- `delete` also deletes the snapshots of the blob.
- A signed URL has no maximum time, but the expiry must be in the future.
- For a signed upload URL, the client must send the header `x-ms-blob-type: BlockBlob` with the PUT. Azure does not enforce the `contentType` of `SignedUrlOptions`. A successful upload answers 201:

```bash
curl -X PUT -H 'x-ms-blob-type: BlockBlob' \
  --data-binary @2.png "$UPLOAD_URL"
```

### Memory disk

Use the memory disk in tests. It gives fake URLs and has no options. See [Testing](#testing).

## Custom drivers

Implement `DriverContract`, and register it in a [provider](providers.md):

```dart
Storage.manager.register('dropbox', DropboxDriver());
await Storage().disk('dropbox').put('notes/a.txt', 'hello', exact: true);
```

## Errors

All errors extend `StorageException` and have the `key`:

| Error | When |
| --- | --- |
| `FileNotFoundException` | the file does not exist |
| `PermissionDeniedException` | a file system permission error, or a 403 from S3 or Azure |
| `InvalidKeyException` | an unsafe key |
| `UnsupportedOperationException` | the driver cannot do this, like `setVisibility` on Azure |
| `DriverException` | any other error. The first error is in `cause`. On Azure, a missing container and a copy that stays pending also give it |

A key with `..` or a null byte throws `InvalidKeyException`. So a user cannot get files outside the disk.

## Testing

To replace a disk with a memory disk in a test and check its files, see [Testing](testing.md#test-file-storage).

## Without Dox

`dox_storage` also works on its own:

```bash
dart pub add dox_storage
```

Make a `DriveManager` with your disks:

```dart
import 'dart:io';

import 'package:dox_storage/dox_storage.dart';

Map<String, String> env = Platform.environment;

DriveManager drive = DriveManager(
  defaultDisk: 'local',
  disks: <String, DriverContract>{
    'local': LocalDriver(LocalDriverConfig(
      root: 'storage',
      urlBase: 'https://app.test/uploads',
      atomicWrites: true, // off by default
      appKey: env['APP_KEY'], // signs local URLs
    )),
    's3': S3Driver(S3DriverConfig(
      bucket: 'my-bucket',
      region: 'us-east-1',
      accessKeyId: env['AWS_ACCESS_KEY_ID']!,
      secretAccessKey: env['AWS_SECRET_ACCESS_KEY']!,
    )),
    'azure': AzureBlobDriver(AzureBlobDriverConfig(
      accountName: env['AZURE_STORAGE_ACCOUNT']!,
      accountKey: env['AZURE_STORAGE_KEY']!,
      container: 'files',
    )),
  },
);

Disk disk = drive.use('s3'); // or drive.use() for the default disk
```

To add your own driver, call `drive.register('dropbox', DropboxDriver())`. For file modes, give `LocalDriverConfig(permissions: LocalPermissions())`.

The config classes have the disk options of a Dox config with other names, and three more fields:

| Class | Field | Default | What it does |
| --- | --- | --- | --- |
| `S3DriverConfig` | `multipartPartSize` | 8 MiB | the part size of `putStream`, from 5 MiB to 5 GiB |
| `AzureBlobDriverConfig` | `blockSize` | 8 MiB | the block size of `putStream`, from 1 byte to 4000 MiB. Another size throws an ArgumentError |
| `AzureBlobDriverConfig` | `copyTimeout` | 5 minutes | how long `copy` waits for a pending copy |

### Checking a local signed URL

Check a local signed URL in the route that serves the file:

```dart
LocalDriver local = LocalDriver(localConfig);
bool ok = local.verifySignedUrl(keyFromPath, req.uri.queryParameters);
if (!ok) {
  return response('Forbidden').statusCode(403);
}
```

## Next steps

- [File upload](../guides/file-upload.md): a full upload route, from the DTO to the URL.
- [Request](../the-basic/request.md): read an uploaded file.
- [Static files and SPA](../guides/static-files.md): serve a folder.
