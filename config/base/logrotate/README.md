`config.cfg` is a sample file for rotating server logs and organized them by year / month.

It's a parameterized file and can be transformed using `template-text`, with options shown in `sample.yaml`. Put the generated files in `/etc/logrotate.d/<your-filename>` and test with `logrotate --force /etc/logrotate.d/<your-filename>`.

following are fields of in the config yaml file:

 - `root`: path to your serverbase root
 - `logdir`: path to logrotate default output dir
 - `datedir`: path to organize logs by dates
 - `keepdays`: archives in `datedir` older than this many days are deleted after each rotation.
   required. `rotate` only counts files in `logdir`, and every rotated file is moved out to `datedir`,
   so without this nothing is ever deleted.
