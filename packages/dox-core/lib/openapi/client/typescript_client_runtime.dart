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
  query?: object;
  body?: unknown;
  form?: object;
  blob?: boolean;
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
      init.body = this.form(call.form);
    } else if (call.body !== undefined) {
      headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(call.body);
    }
    const res = await fetch(this.baseUrl + path + this.search(call.query), init);
    if (res.ok && call.blob) return (await res.blob()) as T;
    const body = await this.content(res);
    if (res.ok) return body as T;
    const errors = res.status === 422 ? ApiValidationException.read(body) : null;
    throw errors === null
      ? new ApiException(res.status, body)
      : new ApiValidationException(body, errors);
  }

  private search(query: object | undefined): string {
    const params = new URLSearchParams();
    for (const [key, value] of Object.entries(query ?? {})) {
      for (const item of Array.isArray(value) ? value : [value]) {
        if (item !== undefined && item !== null) params.append(key, String(item));
      }
    }
    const text = params.toString();
    return text === '' ? '' : `?${text}`;
  }

  private form(values: object): FormData {
    const form = new FormData();
    for (const [key, value] of Object.entries(values)) {
      for (const item of Array.isArray(value) ? value : [value]) {
        if (item === undefined || item === null) continue;
        if (item instanceof Blob) form.append(key, item);
        else form.append(key, isObject(item) ? JSON.stringify(item) : String(item));
      }
    }
    return form;
  }

  private async content(res: Response): Promise<unknown> {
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
