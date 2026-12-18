# CommunityTV

Community show lists shared by CRTodi users. Lists are grouped by country and
username:

```
CommunityTV/<Country>/<Username>/<ListName>.json
```

For example: `CommunityTV/Italy/Luke133/Anni2000.json`.

## File format

```json
{
  "name": "Anni 2000",
  "description": "Cartoni e serie cult degli anni 2000 da rivedere in TV.",
  "country": "Italy",
  "author": "Luke133",
  "shows": [
    {"title": "Detective Conan", "type": "tv", "year": 1996},
    {"title": "Il Signore degli Anelli", "type": "movie", "year": 2001}
  ]
}
```

- `name`: title of the list shown in the app.
- `description`: optional short description.
- `country` / `author`: must match the folders (optional inside the file).
- `shows`: list of titles. `type` is `tv` (series) or `movie`, `year` is
  optional and used to pick the right result when resolving through add-ons.
  `note` is an optional free text shown in the app.

## Adding a list

1. Create the folders `CommunityTV/<Country>/<Username>/` (your GitHub
   username is fine as `<Username>`).
2. Add a `.json` file with the format above.
3. Open a pull request on
   [Luke133yt/CRTodi](https://github.com/Luke133yt/CRTodi).

The app reads the lists straight from this folder, so a merged pull request
shows up in CRTodi's Home screen without an app update.
