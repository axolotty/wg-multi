// Abridged GitHub "releases/latest" response. Real structure and field names
// (from api.github.com), with names, URLs and the author adapted to this repo.
enum ReleaseFixture {
    static let latest = #"""
{
  "url": "https://api.github.com/repos/axolotty/wg-multi/releases/356804776",
  "assets_url": "https://api.github.com/repos/axolotty/wg-multi/releases/356804776/assets",
  "upload_url": "https://uploads.github.com/repos/axolotty/wg-multi/releases/356804776/assets{?name,label}",
  "html_url": "https://github.com/axolotty/wg-multi/releases/tag/v7.0.1",
  "id": 356804776,
  "author": {
    "login": "axolotty",
    "id": 1,
    "type": "User",
    "site_admin": false
  },
  "node_id": "RE_kwDOC8ppZc4VRGio",
  "tag_name": "v7.0.1",
  "target_commitish": "main",
  "name": "v7.0.1",
  "draft": false,
  "immutable": false,
  "prerelease": false,
  "created_at": "2026-07-17T18:45:11Z",
  "updated_at": "2026-07-20T16:15:53Z",
  "published_at": "2026-07-20T15:10:05Z",
  "assets": [
    {
      "url": "https://api.github.com/repos/axolotty/wg-multi/releases/assets/892606150",
      "id": 892606150,
      "node_id": "RA_kwDODKw3uc41NBbG",
      "name": "SHA256SUMS",
      "label": "",
      "uploader": {
        "login": "github-actions[bot]",
        "id": 41898282,
        "type": "Bot",
        "site_admin": false
      },
      "content_type": "text/plain",
      "state": "uploaded",
      "size": 300,
      "digest": "sha256:4fd0bf8b248d6a2c9f8a2701af24241e577d0995c5bba6cdcc2e4cf81ed13cac",
      "download_count": 0,
      "created_at": "2026-12-16T21:45:28Z",
      "updated_at": "2026-12-16T21:45:29Z",
      "browser_download_url": "https://github.com/axolotty/wg-multi/releases/download/v7.0.1/SHA256SUMS"
    },
    {
      "url": "https://api.github.com/repos/axolotty/wg-multi/releases/assets/892606155",
      "id": 892606155,
      "node_id": "RA_kwDODKw3uc41NBbL",
      "name": "WG-multi-7.0.1.zip",
      "label": "",
      "uploader": {
        "login": "github-actions[bot]",
        "id": 41898282,
        "type": "Bot",
        "site_admin": false
      },
      "content_type": "application/zip",
      "state": "uploaded",
      "size": 4200000,
      "digest": "sha256:12bccbf21c9e85fc4a291a1cc701b875534f460433197ef4aa7924cfbe2d7554",
      "download_count": 0,
      "created_at": "2026-12-16T21:45:28Z",
      "updated_at": "2026-12-16T21:45:30Z",
      "browser_download_url": "https://github.com/axolotty/wg-multi/releases/download/v7.0.1/WG-multi-7.0.1.zip"
    },
    {
      "url": "https://api.github.com/repos/axolotty/wg-multi/releases/assets/892606153",
      "id": 892606153,
      "node_id": "RA_kwDODKw3uc41NBbJ",
      "name": "WG-multi-7.0.1.zip.sig",
      "label": "",
      "uploader": {
        "login": "github-actions[bot]",
        "id": 41898282,
        "type": "Bot",
        "site_admin": false
      },
      "content_type": "application/octet-stream",
      "state": "uploaded",
      "size": 89,
      "digest": "sha256:10dfcb7c4e9a608ac78e2cbab968987dd3b4bc3dba672405a17ac4cf296ad96e",
      "download_count": 0,
      "created_at": "2026-12-16T21:45:28Z",
      "updated_at": "2026-12-16T21:45:30Z",
      "browser_download_url": "https://github.com/axolotty/wg-multi/releases/download/v7.0.1/WG-multi-7.0.1.zip.sig"
    }
  ],
  "tarball_url": "https://api.github.com/repos/axolotty/wg-multi/tarball/v7.0.1",
  "zipball_url": "https://api.github.com/repos/axolotty/wg-multi/zipball/v7.0.1",
  "body": "Release notes."
}
"""#
}
