# names

Makes a resource name from the company's naming pattern. The rules are the same on every cloud.

| Input | Meaning |
|---|---|
| `pattern` | the naming pattern. It must contain `{resource}`, which `name` replaces |
| `name` | what the resource is called |
| `max_length` | the longest name the resource type accepts, at least 8 |
| `compact` | keep only letters and digits. Default `false` |

Output: `value`.

- A name that fits is used as it is, or with `compact` just without the other characters.
- A longer name is cut, hyphens left at the end of the cut are dropped, and a hyphen and 6 hex
  characters of the SHA-256 of the full name are added: `acme-orders-dev-api-2936cd`. With
  `compact` there is no hyphen before them, so one more character of the name fits.
- The hash is of the full name, before anything is dropped or cut. So long names that differ only
  near the end, or only in hyphens, stay apart.

**A short compact name has no hash.** `a-b` and `ab` then give the same name. Give such resources
names that differ in letters or digits.

The module changes no upper-case letter and no other character unless `compact` is set. A caller
whose resource type has stricter rules passes a `pattern` and `name` that meet them.
