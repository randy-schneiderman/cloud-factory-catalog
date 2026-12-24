# names

Turns a boundary's naming pattern into one resource name.

| Input | Meaning |
|---|---|
| `pattern` | the boundary's pattern, holding `{resource}` |
| `name` | what replaces `{resource}` |
| `max_length` | longest name the resource takes, at least 8 |
| `compact` | keep only letters and digits. Default `false` |

Output: `value`.

A name longer than `max_length` is cut to `max_length - 7` characters. Trailing hyphens are
dropped, then `-` and 6 hex characters of the SHA-256 of the full name are added. With `compact`
it is cut to `max_length - 6` characters and the hash follows without a hyphen, so a cut name is
exactly `max_length` long. The full name is the pattern with `{resource}` replaced, before
anything is dropped or cut.

Limits:

- With `compact`, names that are short enough get no hash, so two that differ only in other
  characters, such as `a-b` and `ab`, come out the same. Do not use such a pair in one boundary.
- The case of letters is kept.
