# gcp/names

Makes a resource name from the company's naming pattern. It creates nothing.

| Input | Meaning |
|---|---|
| `pattern` | the naming pattern, holding `{resource}`: `context.naming.pattern` |
| `name` | what replaces `{resource}` |
| `max_length` | the longest value allowed, at least 8 |
| `compact` | keep letters and digits only. Default `false` |

Output `value`.

A name longer than `max_length` is cut to `max_length - 7` characters, trailing hyphens are
dropped, and `-` and the first 6 hex characters of the SHA-256 of the full name are added. With
`compact`, the name is cut to `max_length - 6` and the hash is added without a hyphen, so a cut
value is exactly `max_length` long. The hash is of the full name before anything is dropped or cut.

Limits:

- `compact` drops hyphens, so short names such as `a-b` and `ab` give the same value. Long ones
  still differ, by their hash.
- The module keeps the case of the input and, without `compact`, every character. The pattern and the name must fit the
  resource's own naming rules.
