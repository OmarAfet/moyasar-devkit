# relay

The Rails app of [moyasar-devkit](../README.md): it receives Moyasar sandbox webhooks, stores them,
and pushes them to connected `mdk` CLIs over Action Cable.

```sh
bundle install && bin/rails db:prepare
bin/rails server            # web
bundle exec sidekiq         # jobs (or SIDEKIQ_EMBEDDED=1 to run them inside Puma)
bin/rails test
```

See [`../docs/LEARNING.md`](../docs/LEARNING.md) for a file-by-file walkthrough.
