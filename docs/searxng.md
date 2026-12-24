# Web search with SearXNG

The Web server on the Connections page opens pages by itself. To search too, it asks SearXNG, a free
search program that runs on your own PC. SearXNG passes each question on to search engines and needs
no key and no paid service.

You need Docker, such as Docker Desktop on Windows. These steps are for PowerShell. They follow
[SearXNG's own page](https://docs.searxng.org/admin/installation-docker.html) and haven't been tried on
Windows yet.

1. Make two folders:

   ```powershell
   mkdir $HOME\searxng\config, $HOME\searxng\data
   ```

2. Save this as `settings.yml` in the `config` folder, with a long random text of your own as the
   secret. The app needs `json`, which is off unless you add it.

   ```yaml
   use_default_settings: true
   search:
     formats:
       - html
       - json
   server:
     limiter: false
     secret_key: "put a long random text here"
   ```

3. Start it. `127.0.0.1` keeps it to this PC, so nobody else on your network can use it.

   ```powershell
   docker run --name searxng -d -p 127.0.0.1:8888:8080 -v "$HOME\searxng\config:/etc/searxng/" -v "$HOME\searxng\data:/var/cache/searxng/" docker.io/searxng/searxng:latest
   ```

4. On the Connections page, open Web, type `http://localhost:8888` under "Address of your SearXNG" and
   press "Test and list tools". The test searches nothing.

Later, `docker start searxng` starts it again and `docker stop searxng` stops it.

Search engines sometimes turn SearXNG away. It then leaves that engine alone for an hour or longer and
uses the others, and a search says which ones didn't answer.
