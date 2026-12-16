# Owner checklist: luarocks.org for exponentialcms-client

The release workflow (`.github/workflows/release.yml`) turns every tag `v<version>` into a GitHub release with the
source rock and `SHA256SUMS`. luarocks.org has no trusted publishing: an upload needs the API key of the account that
is to own the rock. The workflow uploads only when the repository secret `LUAROCKS_API_KEY` is set, and never a
version that is on luarocks.org already. The rock name `exponentialcms-client` was free on 2026-12-16.

**State (2026-12-16): waiting for the owner.** 0.0.1 is a GitHub release; it is not on luarocks.org yet.

## 1. The account (luarocks.org)

1. Sign up at <https://luarocks.org/register> (or sign in with GitHub) with the account that is to own the rock, under
   the owner's control (an organization address, not a person's).
2. The rock is created by the first upload; nothing has to be reserved before.

## 2. The API key

1. <https://luarocks.org/settings/api-keys>, **Generate New Key**. The key is shown once.
2. Keep it on the server as a root-only file, the same convention as the other registries:

   ```sh
   install -d -m 0700 /root/.config/luarocks
   (umask 077; cat > /root/.config/luarocks/api-key)   # paste the key, then Ctrl-D
   ```

## 3. The repository secret

```sh
gh secret set LUAROCKS_API_KEY -R se7enxweb/exponentialcms-client-lua < /root/.config/luarocks/api-key
```

## 4. Publish the versions released before

Actions, **Release**, **Run workflow**, tag `v0.0.1` (and every later tag released before step 3). The GitHub release
exists and stays unchanged; the luarocks.org step uploads the rockspec and the source rock. The rock then shows on
<https://luarocks.org/modules/OWNER/exponentialcms-client> (OWNER = the account name), and every later tag is
uploaded by itself.

## Afterwards

- Add the account name to the registry link of the client list once it is known.
- A key that leaks: revoke it on <https://luarocks.org/settings/api-keys>, generate a new one, repeat step 3.
