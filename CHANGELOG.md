# Changelog

## 1.0.3 (2026-12-05)

- New read-only REST endpoint `GET /projects/:id/text_format.json` (or `.xml`), giving the text format a project renders in: `{"project": {"id": 58, "identifier": "myproject", "text_formatting": "common_mark"}}`. It uses Redmine's usual API authentication and access rules: anyone who may view the project gets the answer, including anonymous users on public projects; otherwise the same 401, 403 or 404 Redmine gives for the project. Redmine's own project API doesn't include the text format, so API clients (for example tools that write wiki text) can use this to choose Textile or CommonMark markup.

## 1.0.2 (2026-11-30)

- Ruby 4.0: the plugin now loads only `cgi/escape` (the HTML escaping it uses) instead of the whole `cgi` library, which Ruby 4.0 no longer ships by default. No change on earlier Ruby versions.
- Plugin name shown in Administration > Plugins: "Per Project Textile to Markdown Conversion".
- W8 is now "Wiki Include found across project text formats", described as supported and informational only (it read like a fault).
- README reworked: key features, limitations and caveats, requirements (Redmine 6.1 or later; Redmine 7.x should be compatible but is not yet tested), and corrected warning categories W4 and W6.

## 1.0.1 (2026-11-29)

- The confirmation page no longer has an "I have a current backup" tick box,
  which stopped project managers who don't run the server. It shows a warning
  to back up the database (or ask the Redmine administrator) instead.
- Spelling: "colors" in the W6 hint.
- Tables: a check of every table in a real Redmine (8,063 texts) against
  Redmine's own Textile rendering, by rows and filled cells, found tables
  that 1.0.0 turned into text full of `\|` (2,808 texts, mostly ones where
  the table follows a text line directly). Now converted as Redmine reads them:
  - a table directly under a text line, with no blank line between;
  - cells running over several lines (line breaks kept as `<br>`);
  - rows indented with tabs, indented tables, and texts indented as a whole;
  - a header cell below the first row becomes bold (GFM has one header row);
  - a column is aligned only when all its body cells agree (GFM aligns whole
    columns, so one centered label no longer centers a column of long text);
  - table source is written without Pandoc's column padding, so it stays
    easy to edit.

## 1.0.0 (2026-11-28)

First release, for Redmine 6.1.x. (0.1.0 and 0.1.1 were the same plugin,
installed before release; their entries follow.)

- Conversion checked against an inventory of every Textile construct in a real
  Redmine (1,042 wiki pages, about 69,000 issues and notes), and fixed to keep
  the rendering as it was:
  - HTML-like text (`<phone>`, `<Contact Name>`, `<b>`) stays as typed; it was
    hidden or rendered before
  - `>` reply quotes stay quotes; paragraphs led by a space or tab stay code
    blocks
  - lines starting with `1. `, `- `, `+ `, and `===`/`---` under a line, stay
    text
  - `p(.` indents, `(c)`/`(r)`/`(tm)`, acronyms, and `"text(title)":url` links
    are kept
  - mixed bullet and number lists are rebuilt (warning W4)
  - `"text":target` is a link only for Redmine's link targets (`/`, `scheme://`,
    `www.`, `mailto:`): pasted JSON no longer becomes broken links
  - `_(phrase in parentheses)_` keeps its text (it was dropped as a class)
  - styled tables (`table{...}.`, row and cell styles) still convert
  - escapes inside bare URLs are removed (pasted JSON)
- Warning categories: W4 is now "mixed list rebuilt" (raw HTML no longer
  changes); W6 covers styles and classes on headings, tables, rows and quotes.

## 0.1.1 (2026-11-28)

- Fix: `ProjectConverter#convert!` called on its own (own transaction) failed
  with an ArgumentError. The web pages and rake tasks weren't affected: they
  run conversions through the runner, in its transaction.
- Tests: attached images (plain, alt text, linked, sized, thumbnail) resolve to
  the same attachments after conversion; 88 sandbox checks.

## 0.1.0 (2026-11-28)

First release, for Redmine 6.1.x.

- Per-project text format (Textile or CommonMark). New projects default to
  CommonMark; copies keep their source's format; existing projects keep the
  global format at install.
- Text renders in its owner project's format everywhere, including
  cross-project lists, mail, PDF and `{{include}}`.
- Conversion of a project from Textile to CommonMark from Settings > Project:
  confirmation page, dry run, background job with progress page, project
  closed while it runs, one transaction.
- Sub-projects: the confirmation page offers the project's Textile
  sub-projects (all levels); the chosen ones convert with it, in one
  transaction.
- **Warning log**: every dry run and conversion lists what to look at or fix
  by hand (W1 to W9: rendering changes, merged cells, tables without a header,
  raw HTML, lost image floats and classes, block macros, includes across
  formats, failures), each with a link to the item. No upper limit; paged on
  the run's page, complete as a CSV download, and linked from the project's
  Settings.
- Rake tasks for the command line: `convert` (one project, optionally with its
  sub-projects) and `convert_all` (every Textile project), with dry runs and
  CSV output.
- Issue moves and copies from Textile to CommonMark projects convert the
  issue's text when "Convert text" is ticked; the other way is refused.
  Cross-format wiki page moves are refused.
- Conversion mappings documented in README (special cases: `<pre>`, lines
  starting with `[`, lone `~`, wiki links in tables, merged table cells, raw
  HTML, ...).
- **One-way:** no conversion back to Textile. Back up first.
