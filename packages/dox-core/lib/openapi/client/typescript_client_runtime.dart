/// The part of the TypeScript client that is the same for every app.
const String typescriptClientRuntime = r'''
/** The server answered with an error status. */
export class ApiException extends Error {
  readonly status: number;
  /** The JSON of the answer, or its text. */
  readonly body: unknown;

  constructor(status: number, body: unknown) {
    const text = isObject(body) ? body['message'] : body;
    super(typeof text === 'string' && text !== '' ? text : `HTTP ${status}`);
    this.name = 'ApiException';
    this.status = status;
    this.body = body;
  }
}

/**
 * The server did not accept the input (422).
 *
 *     catch (e) {
 *       if (e instanceof ApiValidationException) emailError = e.error('email');
 *     }
 */
export class ApiValidationException extends ApiException {
  /** The messages of each field, by its key in the JSON. */
  readonly errors: Record<string, string[]>;

  constructor(body: unknown, errors: Record<string, string[]>) {
    super(422, body);
    this.name = 'ApiValidationException';
    this.errors = errors;
  }

  /** The first message of `field`, or null when the field is fine. */
  error(field: string): string | null {
    return this.errors[field]?.[0] ?? null;
  }

  /**
   * The errors in a 422 body: `{field: message}`, or
   * `{message, errors: {field: [messages]}}`. Null for another error, like
   * `{code, message}`.
   */
  static read(body: unknown): Record<string, string[]> | null {
    if (!isObject(body)) return null;
    const code = body['code'];
    if (
      Object.keys(body).length === 2 &&
      'message' in body &&
      typeof code === 'string' &&
      /^[a-z_]+$/.test(code)
    ) {
      return null;
    }
    const nested = body['errors'];
    const errors: Record<string, string[]> = {};
    for (const [field, value] of Object.entries(
      isObject(nested) ? nested : body,
    )) {
      errors[field] = Array.isArray(value) ? value.map(String) : [String(value)];
    }
    return errors;
  }
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export interface ApiOptions {
  /** The bearer token. */
  token?: string | null;
  /** Sent with every request, for example an API key. */
  headers?: Record<string, string>;
}

interface ApiCall {
  // `| undefined`, for a project with `exactOptionalPropertyTypes`
  query?: object | undefined;
  body?: unknown;
  form?: object;
  blob?: boolean;
  /** The answer as text, as the server sent it: not decoded. */
  text?: boolean;
}

/**
 * The values as `key` and value pairs. A nested value has bracket keys,
 * which the server reads back: `address[city]`, `tags[]`, `items[0][name]`.
 */
function pairs(values: object | undefined): [string, string | Blob][] {
  const out: [string, string | Blob][] = [];
  for (const [key, value] of Object.entries(values ?? {})) add(out, key, value);
  return out;
}

function add(out: [string, string | Blob][], key: string, value: unknown): void {
  if (value === undefined || value === null) return;
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i++) {
      const item: unknown = value[i];
      const nested = Array.isArray(item) || (isObject(item) && !(item instanceof Blob));
      add(out, nested ? `${key}[${i}]` : `${key}[]`, item);
    }
  } else if (isObject(value) && !(value instanceof Blob)) {
    for (const [name, item] of Object.entries(value)) add(out, `${key}[${name}]`, item);
  } else {
    out.push([key, value instanceof Blob ? value : String(value)]);
  }
}

/** Sends the requests. */
export class ApiBase {
  readonly baseUrl: string;
  /** The bearer token. Set it after a login. Set it to null to log out. */
  token: string | null;
  /** Sent with every request, for example an API key. */
  readonly headers: Record<string, string>;

  constructor(baseUrl: string, options: ApiOptions = {}) {
    this.baseUrl = baseUrl.replace(/\/$/, '');
    this.token = options.token ?? null;
    this.headers = { ...options.headers };
  }

  async send<T>(method: string, path: string, call: ApiCall = {}): Promise<T> {
    const headers: Record<string, string> = {
      Accept: 'application/json',
      ...this.headers,
    };
    if (this.token !== null) headers['Authorization'] = `Bearer ${this.token}`;
    const init: RequestInit = { method, headers };
    if (call.form !== undefined) {
      init.body = this._form(call.form);
    } else if (call.body !== undefined) {
      headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(call.body);
    }
    const res = await fetch(this.baseUrl + path + this._search(call.query), init);
    if (res.ok && call.blob) return (await res.blob()) as T;
    if (res.ok && call.text) return (await res.text()) as T;
    const body = await this._content(res);
    if (res.ok) return body as T;
    const errors = res.status === 422 ? ApiValidationException.read(body) : null;
    throw errors === null
      ? new ApiException(res.status, body)
      : new ApiValidationException(body, errors);
  }

  private _search(query: object | undefined): string {
    const params = new URLSearchParams();
    for (const [key, value] of pairs(query)) params.append(key, String(value));
    const text = params.toString();
    return text === '' ? '' : `?${text}`;
  }

  private _form(values: object): FormData {
    const form = new FormData();
    for (const [key, value] of pairs(values)) form.append(key, value);
    return form;
  }

  /** `value` as a part of a path: `..` and an empty text would call another route. */
  static part(value: unknown): string {
    const text = String(value);
    if (text === '' || text === '.' || text === '..') {
      throw new Error(`Not a part of a path: '${text}'`);
    }
    return encodeURIComponent(text);
  }

  private async _content(res: Response): Promise<unknown> {
    const text = await res.text();
    if (text === '') return null;
    if (!(res.headers.get('content-type') ?? '').includes('json')) return text;
    try {
      return JSON.parse(text);
    } catch {
      return text;
    }
  }
}
''';
