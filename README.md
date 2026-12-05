# model-updater
Bash script to update locally installed AI models that are being used with Ollama

This is a bash script I vibe coded with Claude that first checks that Ollama is installed and that the Ollama service is responding.

It shows a numbered table of your installed models with each one's name, ID, size and last-modified date.

You can choose what to update:

A number or a name (for example 2 or llama3.1:8b) updates that one model. You can leave off :latest.


a updates every model, after asking you to confirm.


r reloads the list.


q quits, and so do Ctrl‑C and Ctrl‑D.


Each update runs ollama pull, which is how Ollama upgrades a model. Afterwards the script compares the model's ID before and after, so it tells you whether the model was updated or was already up to date.

Errors are logged to /var/log/model-updater/model-updater.log with a timestamp. This includes the Ollama service not responding, a failed listing, or a failed pull along with Ollama's last error lines.

To install it, save it as model-updater.sh, then do the following from a bash prompt:

$ chmod +x model-updater.sh
$ sudo mv model-updater.sh /usr/local/bin/    # optional, so you can run it from anywhere
$ model-updater.sh # Or ./model-updater.sh if you're in the same directory.

The first time you run it, it asks for your sudo password once. Only root can create folders in /var/log, so it uses sudo to create /var/log/model-updater and make you the owner. After that it runs without sudo. If sudo isn't available, it logs to ~/.local/state/model-updater/ instead and tells you so.

Open WebUI will see updated models right away because it reads them from the same Ollama server. If your Ollama server isn't at the default address, run it like this: OLLAMA_HOST=http://host:11434 model-updater.sh.
