# Redmine Plugin - Project Setting for Text Format

Plugin id: `redmine_project_text_format`. Version 1.0.1. Tested on Redmine 6.1.6.
Source: <https://github.com/highdeserthacker/redmine-project-textile-markdown>.

Lets each Redmine project use its own text format, **Textile** or **CommonMark
(Markdown)**, and converts a project's text from Textile to CommonMark when
you switch it.

> **This is a one-way trip.**
> - Conversion goes from Textile to CommonMark only. There is no undo.
> - **Back up your database before converting.**
> - Removing the plugin makes every project render in the global format
>   again. Projects that hold CommonMark text (new projects, converted ones)
>   would then render wrongly if the global format is Textile.

## What it does

- **Per-project format.** The project form (new project, and Settings >
  Project) gets a "Text formatting" field. New projects default to
  CommonMark; the creator can choose Textile. A copied project keeps the
  format of the project it copies. At install, every existing project gets the
  current global format, so nothing changes for them.
- **Mixed rendering.** Every piece of text is rendered in the format of the
  project that owns it, wherever it's shown: cross-project issue lists, My
  page, Activity, Search, emails, PDF, and `{{include}}` of a page from
  another project. Editors (toolbar, preview, help, new wiki pages) follow the
  project you're working in. Incoming email and mentions follow the target
  project. Text outside any project (welcome text, email header and footer)
  uses the global setting (Administration > Settings > General).
- **Converting a project.** On a Textile project that has text, choose
  CommonMark in Settings > Project. A confirmation page shows what will be
  converted, an estimate, and the `{{include}}` links that join the project
  to Textile projects. You can run a **dry run** first: it converts in memory,
  writes nothing, and lists the items whose rendering changes most. Converting
  then runs as a background job, with a progress page:
  - the project is **closed (read-only)** meanwhile, and reopened after
  - everything is converted in **one transaction**: all text, every wiki page
    version, issue notes and description history. If anything fails, nothing
    is written
  - no journals, notifications or "updated" dates are created
  - a project with no text yet can switch format freely, either way
  - a CommonMark project can't be switched back to Textile
- **Sub-projects.** When the project has sub-projects (any level) that use
  Textile, the confirmation page lists them with their sizes and offers
  "Also convert these sub-projects" (unticked). Only active sub-projects where
  you have Edit project are offered; the others are listed, with the reason.
  The project and the chosen sub-projects are closed together and convert in
  one transaction: all or nothing.
- **Warning log.** Every dry run and conversion records a log of what to look
  at, or fix by hand, afterwards, with a link to each item (see below). It's
  shown on the run's page, can be downloaded as CSV, and stays reachable from
  the project's Settings ("Last conversion report").
- **Moving issues** from a Textile project to a CommonMark project (move, bulk
  move, copy) needs the **Convert text** box ticked, and then converts the
  issue's text and history. From CommonMark to Textile, issues with text are
  refused. **Wiki pages** can't move between projects with different formats
  (0.1.0).

## Conversion mappings

How Textile becomes Redmine CommonMark, as tested on Redmine 6.1.6 with
Pandoc 3.1 (`test/sandbox_test.rb`). The rule throughout: **the page should
look as it did in Redmine's Textile.** Where CommonMark would read something
differently, it's protected or rewritten. "Kept" means copied unchanged.

| Textile | CommonMark | Notes |
|---|---|---|
| `h2. Title` | `## Title` | |
| `*bold*`, `_italic_` | `**bold**`, `*italic*` | |
| `+underlined+` | `<u>underlined</u>` | the same as the CommonMark toolbar's Underline button |
| `-struck-` | `~~struck~~` | |
| `@code@` | `` `code` `` | |
| `<pre>...</pre>` | a fenced code block (```` ``` ````) | content kept exactly, including `<tags>` and `&lt;` entities, which show as typed, as before |
| `<pre><code class="ruby">` | ```` ```ruby ```` | syntax highlighting as before |
| `bq. quote` | `> quote` | |
| lines starting with `>` (Redmine's reply quoting), `>>` | `>`, `> >` | quotes, as before |
| a paragraph starting with a space or tab (after a blank line) | a fenced code block | Redmine's Textile showed it as a code block |
| `* item`, `** nested`, `# numbered` | `- item`, indented `- nested`, `1. numbered` | up to any depth |
| mixed lists (`*#`, `#*`) | rebuilt as a nested CommonMark list | flagged (W4) to check the nesting |
| lines starting with `1. `, `- `, `+ ` (plain text in Textile) | kept as text (`1\.`, `\-`) | CommonMark would make lists of them |
| a line of `===` or `---` under a text line | kept as text | CommonMark would make the line above a heading. A `----` on its own is a rule in both |
| table with a `\|_.` header row | GFM table | |
| table without a header row | GFM table with an **empty header row** | GFM tables need a header; it shows as a thin empty top row |
| cell alignment `=.`, `<.`, `>.` | column alignment, only when every body cell in the column has it | GFM aligns whole columns; a column with mixed alignments is left as default |
| a header cell (`\|_.`) below the first row | a **bold** cell | GFM has one header row |
| a cell running over several lines (Textile ends a row only at a newline after `\|`) | the row on one line, each line break kept as `<br>` | |
| a table directly under a text line (no blank line) | the text, a blank line, then the table | as Redmine's Textile reads it |
| an indented table, or a text indented as a whole | the table, not a code block | Redmine applies table rules before treating indented text as code |
| table cell spans (`\2.`, `/2.`) | plain cells | **layout changes**: GFM can't merge cells. Flagged (W2) |
| `table{style}.`, `table(class).`, row `{style}.`, cell `{style}.`, `h2{style}.` | the table, row, cell or heading without the style | flagged (W6); the table itself still converts |
| `"text":http://url` | `[text](http://url)` | |
| `!image.png!`, `!image.png!:url` | `![](image.png)`, `[![](image.png)](url)` | attached images still resolve |
| `!>image.png!` (float) | `![](image.png)` | the float is lost |
| `%{color:red}text%` | `<span style="color:red;">text</span>` | |
| `p>. text` (alignment), `p{style}. text` | `<div style="...">` | kept |
| `p(. text`, `p((. text` (indent) | `<div style="padding-left:1em;">` (2em, ...) | kept |
| `p(class). text` | `<div>` | the class is dropped (Redmine allows no classes there). Flagged (W6) |
| `fn1.` footnotes | GFM footnotes (`[^1]`) | rendered as a numbered list at the end |
| a line break | a line break | Redmine's CommonMark keeps single newlines as breaks (default setting) |
| `x^2^`, `H~2~O` | kept, `~` escaped as `\~` | Redmine's Textile showed them as typed; so does the result (a lone `~` would otherwise strike through) |
| `--`, `->`, `"quotes"`, `...`, `3 x 4` | kept | no "smart" dashes or curly quotes |
| `(c)`, `(r)`, `(tm)` | kept | Redmine's Textile shows them as typed |
| `ABC(Full name)` (acronym) | `<abbr title="Full name">ABC</abbr>` | shows "ABC" with a tooltip, as before |
| `"text(title)":url` | `[text](url "title")` | |
| `"text":target` where target isn't `/...`, `scheme://`, `www.` or `mailto:` (pasted JSON, `"Page":name`) | kept as text | Redmine's Textile makes no link of these; Pandoc would |
| `_(phrase in parentheses)_`, `*(...)*` | `*(phrase in parentheses)*` | Pandoc would read the parentheses as a class and drop the text |
| entities (`&nbsp;`, `&amp;`, `&copy;`, ...) | kept | |
| a line starting with `[word]` | kept, `[` protected | Pandoc would drop it as a link alias; Redmine's Textile has no aliases |
| `[[Page]]`, `[[Page\|Label]]`, `[[project:Page#Section]]` | kept | in tables, the `\|` is escaped so the cell doesn't split |
| `#123`, `##123`, `r42`, `commit:`, `source:`, `document#3`, `attachment:file.pdf`, `version:"1.0"`, `user:name`, `@user` | kept | |
| macros: `{{toc}}`, `{{include(...)}}`, ... | kept | |
| `{{collapse ... }}` | kept, its inner text converted | other block macros keep their inner text as it was |
| `<notextile>*text*</notextile>`, `==*text*==` | `\*text\*` | shown as typed |
| HTML tags typed in the text (`<b>`, `<br>`, `<phone>`, `<Contact Name>`) | kept **as text** (`&lt;b>`) | Redmine's Textile showed them as typed; CommonMark would hide unknown tags (losing the text) or render known ones |
| `<code>...</code>`, `<!-- comment -->` | kept | code as code; comments hidden, as before |

## Warning log

Each run lists, for current content (issues, notes, wiki pages, forum
messages, news, documents, the project description), the items to look at.
Old wiki versions and description history are converted and counted, not
listed. There is no upper limit: the page shows totals per category and pages
through the list (100 per page, filter by category); **Download all as CSV**
gives every entry (category, project, item, link, detail), with full links when
Administration > Settings > General has a host name.

| | Category | What to do |
|---|---|---|
| W1 | Rendering changed a lot (under 90% of rendered words match) | compare the page with its previous version |
| W2 | Merged table cells | rearrange the table, or accept the new layout |
| W3 | Table without a header (an empty header row was added) | type the column names into it |
| W4 | Raw HTML now rendered | Textile showed the tags as text; check the result |
| W5 | Image float lost | move the image if the layout needs it |
| W6 | Style class lost | usually nothing |
| W7 | Block macro with Textile inside (other than `{{collapse}}`) | convert that part by hand |
| W8 | Include across formats (includes, or is included by, a page in the other format) | check how the included part looks |
| W9 | Failed to convert (failed runs only; nothing was written) | fix or simplify the item, and run again |

A dry run gives the same log before anything changes, so you can plan the
work, or fix things in Textile first.

## Requirements

- Redmine 6.1.x.
- **Pandoc** 2.x or 3.x, **only for conversion.** Without it, everything else
  works; conversion and cross-format issue moves are then disabled.

## Installing Pandoc

**Package or source installs of Redmine:** install your distribution's
package (`apt install pandoc`, `dnf install pandoc`, ...) and check it with
`pandoc --version`.

**Docker, official `redmine` image:** the image has no Pandoc. Build your own
image on top of it:

```dockerfile
FROM redmine:6.1.6
RUN apt-get update \
 && apt-get install -y --no-install-recommends pandoc \
 && rm -rf /var/lib/apt/lists/*
```

Keep this Dockerfile in a folder of its own (for example `redmine/image/`),
**not** in the folder that holds `files/`, or the build sends all your
attachments to Docker. In `docker-compose.yaml`:

```yaml
  redmine:
    build:
      context: ./redmine/image
    image: myorg/redmine:6.1.6
```

Then `docker compose build redmine` and `docker compose up -d redmine`. Note:

- `docker compose pull` no longer updates Redmine. To upgrade, change the
  `FROM` tag, rebuild, and recreate the container.
- Check with `docker exec <container> pandoc --version`, then in
  Administration > Plugins > Configure, which shows Pandoc's version and a
  sample conversion.

**Other images** (for example Bitnami): add Pandoc the same way, with that
image's package manager.

## Install

1. Back up your database.
2. Put it in `<redmine>/plugins/redmine_project_text_format`. The folder must
   have that name (the plugin id), not the repository's:

       git clone https://github.com/highdeserthacker/redmine-project-textile-markdown.git plugins/redmine_project_text_format

3. Run `bundle exec rake redmine:plugins:migrate RAILS_ENV=production`. In the
   official Docker image, set `REDMINE_PLUGINS_MIGRATE=1` and the entrypoint
   runs it on start.
4. Restart Redmine.
5. Administration > Plugins > Configure: check the Pandoc status.

## Uninstall

Read the one-way warning at the top first. Then:

    bundle exec rake redmine:plugins:migrate NAME=redmine_project_text_format VERSION=0 RAILS_ENV=production

Remove the folder, and restart Redmine. Converted text stays converted.

## Settings

Administration > Plugins > Configure:

- **Pandoc command:** `pandoc` by default, or a full path. It's run directly
  (no shell) as `pandoc -f textile -t gfm --wrap=preserve`.
- **Timeout:** seconds per Pandoc call (default 120).

## Permissions

Changing a project's format, and converting it, need the existing **Edit
project** permission (or admin).

## Command line

Terminal only; there is no admin page for these. In the official Docker image,
prefix them with `docker exec <container>`.

One project (and, with `subprojects=1`, its Textile sub-projects, together):

    bundle exec rake redmine_project_text_format:convert project=<identifier> [subprojects=1] [dryrun=1] [csv=<file>] [user=<login>] RAILS_ENV=production

**All projects at once.** Every project that uses Textile, one after another,
each in its own transaction; it stops at the first failure (the projects
before it stay converted). Run the dry run first: it writes one combined
warning log.

    bundle exec rake redmine_project_text_format:convert_all dryrun=1 csv=/tmp/warnings.csv RAILS_ENV=production
    bundle exec rake redmine_project_text_format:convert_all [archived=1] [csv=<file>] [user=<login>] RAILS_ENV=production

Archived projects are included only with `archived=1`, and can only be
converted from the command line. Both tasks print progress, the summary and
the warning log; `csv=` also writes it as CSV. When every project uses
CommonMark, you can set the global text formatting (Administration > Settings
> General) to CommonMark: from then on nothing depends on this plugin to render
correctly.

## Known limits

- Conversion is good, not perfect. Redmine's own syntax (macros, wiki links,
  issue and revision links, `<pre>` blocks) is protected from Pandoc and put
  back unchanged; the rest is Pandoc's Textile-to-GFM conversion. Read the
  dry-run report.
- Text inside block macros other than `{{collapse}}` is left as it was.
- `ABC(Full name)` acronyms keep their tooltip only where Redmine's CommonMark
  allows `<abbr>` (it does on 6.1).
- Progress counts are shown when the job runs in the same Redmine process as
  the page (the default async job adapter, single process).
- On the global "New issue" form, the page's text-format attribute (used by
  quote reply and list continuation) follows the first project shown until the
  page reloads.
- If Redmine renders an email in the web request (not the default), its
  header and footer use the current project's format.

## License

GPL v2 or later, as Redmine.
