# Sandbox test of redmine_project_text_format. Runs ONLY in a throwaway
# container with its own SQLite database and no network: it writes freely.
# It aborts on any other database. Rerun it after every Redmine upgrade:
#
#   docker run --rm --network none --memory 1g -e REDMINE_PLUGINS_MIGRATE=1 \
#     -v <plugin dir>:/usr/src/redmine/plugins/redmine_project_text_format:ro \
#     -v <work dir>:/sandbox <redmine image with pandoc> \
#     rails runner -e production /usr/src/redmine/plugins/redmine_project_text_format/test/sandbox_test.rb
#
# Optional: /sandbox/samples.json, an array of [kind, id, textile] taken
# read-only from a real Redmine, for timing and quality figures.
require 'json'

$pass = 0
$fail = 0
def check(name, ok, detail = nil)
  if ok
    $pass += 1
    puts "PASS #{name}"
  else
    $fail += 1
    puts "FAIL #{name}#{detail ? " -- #{detail}" : ''}"
  end
end

abort 'not a sandbox' unless ActiveRecord::Base.connection.adapter_name =~ /sqlite/i

Redmine::DefaultData::Loader.load('en') rescue nil
Setting.text_formatting = 'textile'            # as production
Setting.default_projects_modules = %w(issue_tracking wiki boards news documents)
ActionController::Base.allow_forgery_protection = false
ActiveJob::Base.queue_adapter = :async
ActionMailer::Base.delivery_method = :test
ActionMailer::Base.perform_deliveries = false

admin = User.find_by(login: 'admin')
admin.password = admin.password_confirmation = 'sandbox-pass-123'
admin.must_change_passwd = false
admin.save!
User.current = admin

check 'plugin registered', Redmine::Plugin.installed?(:redmine_project_text_format)
check 'column exists', Project.column_names.include?('text_formatting')
check 'table exists', ActiveRecord::Base.connection.table_exists?('project_text_format_conversions')
check 'Pandoc available', RedmineProjectTextFormat::Converter.new.available?, RedmineProjectTextFormat::Converter.new.version

tracker = Tracker.first
status = IssueStatus.first
prio = IssuePriority.first || IssuePriority.create!(name: 'Normal', is_default: true)
def mkproject(ident, fmt)
  p = Project.new(name: ident.capitalize, identifier: ident)
  p.text_formatting = fmt if fmt
  p.enabled_module_names = %w(issue_tracking wiki boards news documents)
  p.trackers = Tracker.all
  p.save!
  p.reload
end

t = mkproject('tproj', 'textile')
m = mkproject('mproj', nil)
check 'new project defaults to common_mark', m.text_formatting == 'common_mark', m.text_formatting
check 'explicit textile kept', t.text_formatting == 'textile'

def wiki(project, title, text)
  w = project.wiki || Wiki.create!(project: project, start_page: 'Wiki')
  page = WikiPage.new(wiki: w, title: title)
  page.content = WikiContent.new(text: text, author: User.current)
  page.save!
  page
end
tinc = wiki(t, 'Shared', "h2. Shared\n\nThis is *bold textile*.")
wiki(m, 'Home', "## Home\n\nSee **bold markdown**.\n\n{{include(tproj:Shared)}}")
minc = wiki(m, 'Inc', "Markdown **strong** text")
wiki(t, 'Main', "h1. Main\n\nIncludes:\n\n{{include(mproj:Inc)}}\n\n* item one\n* item two")
tinc.content.text = "h2. Shared\n\nThis is *bold textile*, version 2."
tinc.content.comments = 'v2'
tinc.content.save!

ti = Issue.create!(project: t, tracker: tracker, status: status, priority: prio, author: admin, subject: 'T issue',
                   description: "Textile *bold* and see #1 and [[Shared]].\n\n<pre><code class=\"ruby\">x = 1 * 2</code></pre>")
ti.reload
ti.init_journal(admin, "A note with _emphasis_ and *bold*.")
ti.save!
mi = Issue.create!(project: m, tracker: tracker, status: status, priority: prio, author: admin, subject: 'M issue',
                   description: "Markdown **bold**")

# --- rendering through real requests
s = ActionDispatch::Integration::Session.new(Rails.application)
s.host! 'sandbox.local'
s.post '/login', params: {username: 'admin', password: 'sandbox-pass-123'}
check 'login', s.response.redirect?, s.response.status

s.get '/projects/mproj/wiki/Home'
body = s.response.body
check 'CM page renders markdown bold', body.include?('<strong>bold markdown</strong>')
check 'CM page includes textile page rendered as textile', body.include?('<strong>bold textile</strong>'), body[/Shared.{0,200}/m]
check 'request scope on CM project (body attr)', body.include?('data-text-formatting="common_mark"')

s.get '/projects/tproj/wiki/Main'
body = s.response.body
check 'textile page renders textile list', body.include?('<li>item one</li>')
check 'textile page includes CM page rendered as CM', body.include?('<strong>strong</strong>'), body[/Includes.{0,300}/m]
check 'request scope on textile project', body.include?('data-text-formatting="textile"')

s.get '/projects/mproj/wiki/Home/edit'
check 'toolbar help link carries format', s.response.body.include?('wiki_syntax?text_formatting=common_mark'), s.response.status
s.get '/help/wiki_syntax?text_formatting=common_mark'
check 'help shows CommonMark syntax', s.response.body =~ /\*\*Strong\*\*|\*\*strong\*\*/i, s.response.body[0, 200]

s.get '/issues?set_filter=1&c[]=subject&c[]=description&f[]=status_id&op[status_id]=*'
body = s.response.body
check 'cross-project issue list: textile issue as textile', body.include?('Textile <strong>bold</strong>'), body[/Textile.{0,80}/m]
check 'cross-project issue list: CM issue as CM', body.include?('Markdown <strong>bold</strong>')

s.get '/projects/tproj/settings'
body = s.response.body
check 'settings: textile project with text shows convert select', body.include?('rptf_text_formatting') && body.include?('text_format_conversions/new')
s.get '/projects/new'
check 'new project form has format select defaulting to CM', s.response.body =~ /project\[text_formatting\].*?selected="selected" value="common_mark"|value="common_mark" selected/m

# --- mail
mail = Mailer.issue_add(admin, ti).message
html = mail.html_part.body.to_s
check 'mail renders textile issue as textile', html.include?('<strong>bold</strong>')
mail = Mailer.issue_add(admin, mi).message
check 'mail renders CM issue as CM', mail.html_part.body.to_s.include?('<strong>bold</strong>')

# --- moves
ti2 = Issue.create!(project: t, tracker: tracker, status: status, priority: prio, author: admin, subject: 'Move me',
                    description: "To move: *bold*.")
ti2.reload
ti2.project = m
check 'textile->CM move without tick refused', !ti2.save && ti2.errors.full_messages.join =~ /Convert text/, ti2.errors.full_messages.join
s.patch "/issues/#{ti2.id}", params: {issue: {project_id: m.id, tracker_id: tracker.id}}
check 'HTTP move without tick refused', Issue.find(ti2.id).project_id == t.id && s.response.body.include?('Convert text'), s.response.status
s.patch "/issues/#{ti2.id}", params: {issue: {project_id: m.id, tracker_id: tracker.id, convert_text_format: '1', notes: 'Moved, *with* a note'}}
moved = Issue.find(ti2.id)
check 'HTTP move with tick saved', moved.project_id == m.id, s.response.status
check 'moved issue text converted', moved.description.include?('**bold**'), moved.description.inspect
mnote = Journal.where(journalized: moved).order(:id).last.notes.to_s
check 'note typed with the move converted', mnote.include?('**with**'), mnote.inspect
b1 = Issue.create!(project: t, tracker: tracker, status: status, priority: prio, author: admin, subject: 'Bulk 1', description: 'Bulk *one*')
b2 = Issue.create!(project: t, tracker: tracker, status: status, priority: prio, author: admin, subject: 'Bulk 2', description: 'Bulk *two*')
s.post '/issues/bulk_update', params: {ids: [b1.id, b2.id], issue: {project_id: m.id, convert_text_format: '1'}}
check 'bulk move with tick moved both', Issue.where(id: [b1.id, b2.id], project_id: m.id).count == 2, s.response.status
check 'bulk moved text converted', Issue.find(b1.id).description.include?('**one**') && Issue.find(b2.id).description.include?('**two**')
s.get "/issues/bulk_edit?ids[]=#{b1.id}"
check 'bulk edit form shows no box for CM issues', !s.response.body.include?('issue_convert_text_format')
b3 = Issue.create!(project: t, tracker: tracker, status: status, priority: prio, author: admin, subject: 'Bulk 3', description: 'Bulk *three*')
s.get "/issues/bulk_edit?ids[]=#{b3.id}"
check 'bulk edit form shows box for textile issues', s.response.body.include?('issue_convert_text_format')
RedmineProjectTextFormat::Current.reset
mi2 = Issue.find(mi.id)
mi2.project = t
check 'CM->textile move of issue with text refused', !mi2.save, mi2.errors.full_messages.join
mpage = WikiPage.find(minc.id)
mpage.wiki = t.wiki
check 'cross-format wiki page move refused', !mpage.save && mpage.errors.full_messages.join =~ /can't move/, mpage.errors.full_messages.join

# --- copy keeps source format
c = Project.copy_from(t)
c.name = 'Tcopy'
c.identifier = 'tcopy'
c.copy(t)
check 'copy keeps source format', c.reload.text_formatting == 'textile', c.text_formatting

# --- conversion via UI: dry run then convert
s.get '/projects/tproj/text_format_conversions/new'
check 'confirmation page 200', s.response.status == 200
links = RedmineProjectTextFormat::ProjectConverter.new(t).include_links
check 'include links detected both ways', links.map {|l| l['direction']}.sort == %w(in out), links.inspect
check 'confirmation page: no cross includes after (all CM)', s.response.body.include?('No {{include}} links')
s.post '/projects/tproj/text_format_conversions', params: {mode_dryrun: '1'}
conv = ProjectTextFormatConversion.order(:id).last
60.times { break unless conv.reload.running?; sleep 0.5 }
check 'dry run done', conv.state == 'done', "#{conv.state} #{conv.message}"
check 'dry run wrote nothing', Project.find(t.id).text_formatting == 'textile' && Issue.find(ti.id).description.include?('*bold*')
s.get "/projects/tproj/text_format_conversions/#{conv.id}"
check 'report page 200', s.response.status == 200

s.get '/projects/tproj/text_format_conversions/new'
check 'confirmation page: backup warning text, no tick box', s.response.body.include?('Back up the database before converting') && !s.response.body.include?('backup_confirmed')
$status_during = nil
module SandboxSpy
  def convert!(**kw)
    $status_during = Project.find(project.id).status
    super
  end
end
RedmineProjectTextFormat::ProjectConverter.prepend(SandboxSpy)
s.post '/projects/tproj/text_format_conversions', params: {mode_convert: '1'}
conv = ProjectTextFormatConversion.order(:id).last
seen_closed = false
120.times do
  seen_closed ||= Project.find(t.id).status == Project::STATUS_CLOSED
  break unless conv.reload.running?
  sleep 0.25
end
check 'conversion done', conv.state == 'done', "#{conv.state} #{conv.message}"
tp = Project.find(t.id)
check 'project now common_mark', tp.text_formatting == 'common_mark'
check 'project status restored to active', tp.status == Project::STATUS_ACTIVE, tp.status
check 'project closed (read-only) while converting', $status_during == Project::STATUS_CLOSED, $status_during.inspect
d = Issue.find(ti.id).description
check 'issue description converted', d.include?('**bold**') && d.include?('#1') && d.include?('[[Shared]]'), d.inspect
check 'pre block became fenced code, content intact', d.gsub("\r\n", "\n").include?("```ruby\nx = 1 * 2\n```"), d.inspect
n = Journal.where(journalized: ti).where.not(notes: [nil, '']).first.notes
check 'note converted', n.include?('*emphasis*') && n.include?('**bold**'), n.inspect
v1 = WikiPage.find(tinc.id).content.versions.order(:version).first.text
check 'old wiki version converted', v1.include?('**bold textile**'), v1.inspect
inc = WikiPage.find_by(wiki_id: t.wiki.id, title: 'Main').content.text
check 'include macro kept verbatim', inc.include?('{{include(mproj:Inc)}}'), inc.inspect
s.get '/projects/tproj/wiki/Main'
check 'converted page renders', s.response.body.include?('<li>item one</li>') && s.response.body.include?('<strong>strong</strong>')
s.get '/projects/tproj/settings'
check 'settings: CM project shows disabled select', s.response.body =~ /id="rptf_text_formatting"[^>]*disabled/

# --- sub-projects (Q34.1)
def mkchild(ident, parent)
  p = mkproject(ident, 'textile')
  p.set_parent!(parent)
  p.reload
end
pp_ = mkproject('pproj', 'textile')
cp_ = mkchild('cproj', pp_)
gp_ = mkchild('gproj', cp_)
[pp_, cp_, gp_].each {|x| wiki(x, 'Home', "h2. #{x.identifier}\n\n*bold*") }
s.get '/projects/pproj/text_format_conversions/new'
check 'confirmation page offers sub-projects', s.response.body.include?('include_subprojects') && s.response.body.include?('2 sub-project'), s.response.body[/sub-project.{0,120}/m]
s.post '/projects/pproj/text_format_conversions', params: {mode_convert: '1', include_subprojects: '1'}
conv = ProjectTextFormatConversion.order(:id).last
120.times { break unless conv.reload.running?; sleep 0.25 }
check 'tree conversion done', conv.state == 'done', "#{conv.state} #{conv.message}"
check 'parent, child and grandchild now CommonMark', [pp_, cp_, gp_].all? {|x| Project.find(x.id).text_formatting == 'common_mark'}
check 'tree statuses restored', [pp_, cp_, gp_].all? {|x| Project.find(x.id).status == Project::STATUS_ACTIVE}
check 'tree in one conversion record', conv.scope_projects.map(&:identifier) == %w(pproj cproj gproj), conv.project_ids
check 'grandchild page converted', WikiPage.find_by(wiki_id: gp_.wiki.id, title: 'Home').content.text.include?('**bold**')
qp_ = mkproject('qproj', 'textile')
qc_ = mkchild('qchild', qp_)
wiki(qp_, 'Home', '*q*')
wiki(qc_, 'Home', '*qc*')
s.post '/projects/qproj/text_format_conversions', params: {mode_convert: '1'}
conv = ProjectTextFormatConversion.order(:id).last
120.times { break unless conv.reload.running?; sleep 0.25 }
check 'without the box only the parent converts', Project.find(qp_.id).text_formatting == 'common_mark' && Project.find(qc_.id).text_formatting == 'textile'
s.get '/projects/qproj/settings'
check 'settings shows Last conversion report link', s.response.body.include?("text_format_conversions/#{conv.id}")

# --- warning log (Q37.1)
wp_ = mkproject('wproj', 'textile')
to_ = mkproject('tother', 'textile')
wiki(to_, 'Shared', 'h2. Other textile')
wiki(wp_, 'Mixed', [
  "|_. A |_. B |\n| 1 | 2 |",               # fine: has a header
  "| no | header |\n| 3 | 4 |",              # W3
  "|\\2. merged |\n| a | b |",             # W2 (and W3)
  "* bullet\n*# numbered under it",          # W4 (mixed list)
  "!>float.png!",                            # W5
  "p(cls). classed",                         # W6
  "{{mymacro\n*inner*\n}}",                 # W7
  "{{include(tother:Shared)}}"               # W8
].join("\n\n"))
120.times {|k| Issue.create!(project: wp_, tracker: tracker, status: status, priority: prio, author: admin, subject: "W #{k}", description: "| x | y |\n| 1 | 2 |") }
s.post '/projects/wproj/text_format_conversions', params: {mode_dryrun: '1'}
conv = ProjectTextFormatConversion.order(:id).last
240.times { break unless conv.reload.running?; sleep 0.25 }
check 'warning dry run done', conv.state == 'done', "#{conv.state} #{conv.message}"
cats = conv.warnings.group(:category).count
check 'warning categories W2 to W8 found', %w(W2 W3 W4 W5 W6 W7 W8).all? {|c| cats[c].to_i > 0}, cats.inspect
check 'W3 for every item with a headerless table (no cap)', cats['W3'].to_i == 121, cats.inspect
mixed = conv.warnings.where(category: 'W2').first
check 'warning links to the wiki page', mixed&.url == '/projects/wproj/wiki/Mixed', mixed&.url
iw = conv.warnings.where(category: 'W3', kind: 'issue').first
check 'warning links to the issue', iw&.url.to_s.start_with?('/issues/'), iw&.url
s.get "/projects/wproj/text_format_conversions/#{conv.id}"
body = s.response.body
check 'report page lists categories with hints', body.include?('Table without a header') && body.include?('Type the column names')
check 'report page pages the list', body.include?('pagination') && body.scan('<td>W').size == 100, body.scan('<td>W').size
s.get "/projects/wproj/text_format_conversions/#{conv.id}?category=W5"
check 'category filter', s.response.body.scan('<td>W5</td>').size == cats['W5'], s.response.body.scan('<td>W5</td>').size
s.get "/projects/wproj/text_format_conversions/#{conv.id}/warnings.csv"
csv = s.response.body
check 'CSV download has every warning', s.response.content_type.to_s.include?('text/csv') && csv.lines.size == conv.warnings.count + 1, "#{csv.lines.size} vs #{conv.warnings.count}"
check 'dry run wrote nothing (warnings)', Project.find(wp_.id).text_formatting == 'textile'

# --- attached images, and a direct convert! (own transaction)
require 'tempfile'
ip_ = mkproject('imgproj', 'textile')
ipage = wiki(ip_, 'Images', "Plain: !shot.png!\n\nAlt: !shot.png(Alt text)!\n\nLink: !shot.png!:http://example.com\n\nSized: !{width:120px}shot.png!\n\nThumb: {{thumbnail(shot.png)}}")
tf = Tempfile.new(['img', '.png']); tf.binmode; tf.write("\x89PNG\r\n\x1a\n" + "\x00" * 64); tf.rewind
Attachment.create!(file: ActionDispatch::Http::UploadedFile.new(tempfile: tf, filename: 'shot.png', type: 'image/png'),
                   author: admin, container: ipage)
img_srcs = lambda do
  s.get '/projects/imgproj/wiki/Images'
  Nokogiri::HTML5(s.response.body).at_css('div.wiki.wiki-page').css('img').map {|i| i['src']}
end
before_imgs = img_srcs.call
RedmineProjectTextFormat::ProjectConverter.new(ip_).convert!
check 'direct convert! (own transaction) works', Project.find(ip_.id).text_formatting == 'common_mark'
after_imgs = img_srcs.call
check 'attached images resolve the same after conversion', before_imgs.size == 5 && before_imgs == after_imgs, "#{before_imgs.inspect} / #{after_imgs.inspect}"

# --- no leak between requests
s.get '/projects/tcopy/wiki'
check 'textile copy still textile after CM requests', s.response.body.include?('data-text-formatting="textile"')

# --- tables with wiki links, smart punctuation
c = RedmineProjectTextFormat::Converter.new
md = c.convert("|_. No |_. Topic |\n| 1 | [[PageA|Label A]] |\n\nGo --> there, \"quoted\"\nline two")
html = Redmine::WikiFormatting.to_html('common_mark', md)
check 'table with piped wiki link keeps 2 columns', html.scan('<td').size == 2 && md.include?('[[PageA\\|Label A]]'), md
check 'no smart punctuation', md.include?('-->') || md.include?('--\\>'), md
check 'plain line breaks', md.include?("there, \"quoted\"\nline two"), md.inspect
md2 = c.convert("Intro.\n\n[CustomerName] is requesting info.\n\n[Sender]\n\n[[Wiki]] link first")
check 'paragraph starting with [word] kept', md2.include?('CustomerName') && md2.include?('is requesting info.') && md2.include?('Sender') && md2.include?('[[Wiki]]'), md2.inspect
md3 = c.convert("H~2~O and ~home, see http://h.example/~user and @a~b@\n\n-struck-")
h3 = Redmine::WikiFormatting.to_html('common_mark', md3)
v3 = h3.gsub(/<[^>]*>/, '')
check 'single tildes stay literal', !h3.include?('<del>2</del>') && v3.include?('H~2~O') && h3.include?('<del>struck</del>'), md3.inspect
check 'tilde in URL and code untouched', md3.include?('http://h.example/~user') && md3.include?('`a~b`'), md3.inspect
md4 = c.convert("<pre>\nx &lt;tag&gt;\n</pre>")
check 'pre entities kept as typed', md4.include?('x &lt;tag&gt;'), md4.inspect
md5 = c.convert("[ex]http://example.com\n\nnext")
check 'alias-like line kept as typed', md5.include?('ex') && md5.include?('http://example.com') && md5.include?('next'), md5.inspect
# --- parity with Redmine's Textile (from the construct inventory): the visible text must match
parity = {
  'placeholder tags' => "Dear <Contact Name>, call <phone> or write to <customer>.",
  'typed html' => "<q>quoted</q> <b>bold</b> a<br>b",
  'code tag' => "Use <code>x < 1</code> here",
  'code span with tag' => "Type @<b>@ for bold",
  '> quote lines' => "Reply text\n> quoted line\n> second quoted",
  '>> nested quote' => "> outer\n>> inner",
  'tab-led block' => "Para.\n\n\tStarts with a tab\n\tand another",
  'space-led block' => "Para\n\n    four spaces\n    again",
  '1. lines' => "Intro\n1. first\n2. second",
  '- lines' => "Intro\n- one\n- two",
  'setext ---' => "Title\n-----\nText",
  'p( indent' => "p(. Indented one\n\np((. Indented two",
  'glyphs' => "Brand(c) Name(r) Thing(tm)",
  'acronym' => "The GDX(Green Data Exchange) system",
  'titled link' => "\"Example(Hover title)\":http://example.com",
  'mixed list' => "* bullet\n*# numbered inside\n*# second",
  'deep mixed' => "# one\n#* bullet under one\n#** deeper\n# two",
  'tabs in table' => "|_.\tA\t|_.\tB\t|\n|\t1\t|\t2\t|",
  'pasted JSON' => "data: [{\"name\":\"Datasheet\",\"url\":\"http://example.com/a.pdf?x=1&y=2\",\"size\":12}]",
  'relative "link":page (text in Redmine)' => "See \"Page\":other_page here",
  'italic phrase in parentheses' => "Imported - 5020 _(85 parts are not imported)_ and *(bold aside)*",
  'valign header cells' => "|-.\tItem Number\t|-.\tSupplier\t|\n|\t905798\t|\tACME\t|",
  'not an acronym (email inside)' => "John G Ozinga III(440-285-0373;john@example.com)of De Nora",
  'two-letter acronym' => "The EU(European Union) rules",
  'styled table' => "table{width:80%}.\n{background:#ddd}. |_. A |_. B |\n|{color:red}. 1 |(cls). 2 |"
}
visible = ->(h) { CGI.unescapeHTML(h.gsub(/<[^>]*>/, '')).gsub(/[[:space:]\u00a0]+/, '') }
parity.each do |name, src|
  md = c.convert(src)
  tx = visible.(Redmine::WikiFormatting.to_html('textile', src))
  cm = visible.(Redmine::WikiFormatting.to_html('common_mark', md))
  check "parity: #{name}", tx == cm, "#{md.inspect} => #{cm.inspect} vs #{tx.inspect}"
end
qh = Redmine::WikiFormatting.to_html('common_mark', c.convert("Reply\n> quoted"))
check 'quote stays a blockquote', qh.include?('<blockquote>'), qh
ih = Redmine::WikiFormatting.to_html('common_mark', c.convert("Para\n\n\tcode here"))
check 'indented block stays a code block', ih.include?('<pre>'), ih
th2 = Redmine::WikiFormatting.to_html('common_mark', c.convert("table{width:80%}.\n{background:#ddd}. |_. A |_. B |\n|{color:red}. 1 |(cls). 2 |"))
check 'styled table still converts to a table', th2.include?('<table>') && th2.scan('<td').size == 2, th2
jh = Redmine::WikiFormatting.to_html('common_mark', c.convert("{\"name\":\"x\"}"))
check 'pasted JSON makes no link', !jh.include?('<a'), jh
ah = Redmine::WikiFormatting.to_html('common_mark', c.convert("GDX(Green Data Exchange)"))
check 'acronym keeps its tooltip', ah.include?('<abbr title="Green Data Exchange">GDX</abbr>'), ah
mh = Redmine::WikiFormatting.to_html('common_mark', c.convert("* bullet\n*# one\n*# two"))
check 'mixed list nests an ordered list in a bullet', mh =~ %r{<ul>\s*<li>bullet\s*<ol>}m, mh
# --- table structure must match Redmine's Textile (rows and non-empty cells)
tshape = lambda do |h|
  h = h.gsub(%r{<thead>\s*<tr>(?:\s*<th[^>]*>\s*</th>)*\s*</tr>\s*</thead>}, '')
  (h.split('<table')[1..] || []).map do |t|
    trs = t.split('<tr')[1..] || []
    [trs.size, trs.sum {|tr| tr.scan(%r{<t([dh])[^>]*>(.*?)</t\1>}m).count {|_, x| x.gsub(/<[^>]*>|&nbsp;|\s|\u00a0/, '').present?}}]
  end
end
tables = {
  'multi-line cells' => "table{width:80%}.\n{background:#ddd}. |_.  |_. Feature|\n|=. Questions|=. Capability|\n|\nFirst question?\nSecond question?\n&nbsp;\n|\nAnswer one\n&nbsp;\n|\n{background:#ddd}. |_.  |_. Feature two|\n|=. Questions|=. Capability|\n|\nThird?\n|\nAnswer\n|\n",
  'table right after a text line' => "_Parts_:\n|_. Item |_. MPN |\n| 003-0044 | 84661 |\n| 003-0045 | 83221 |",
  'indented table' => "Intro.\n\n _Parts_:\n |_.\tIPN\t|_.\tMPN\t|\n |\t125209\t|\t205205-7\t|\n\nAfter.",
  'whole text indented' => "\n\n |_.Login|_.Name|\n |client_x|Joanna|\n",
  'tab-indented rows' => "|_. A |_. B |_. C |\n|/2. x |\t1\t|\t2\t|\n\t\t|\t3\t|\t4\t|",
  'table ends the text' => "* item\n\n|*Login*|*Password*|\n|client|secret|\n",
  'rows led by one space, mid-paragraph' => "Part:\n |_.\tIPN\t|_.\tMPN\t|\n |\t128274\t|\tSSRR-BL\t|\n\nAfter",
  'table in a > quote' => "Reply\n\n> |Action|Date|\n> |Notify|today|\n> |Approve||\n\nMore",
  'header row ending in |-. (joined with the next)' => "_Parts_:\n|-.\tIPN\t|-.\tMFN\t|-.\n|\t1007684V\t|\tAVAGO\t|\n|\t1007685W\t|\tAVAGO\t|",
  'cell of question marks' => "|_. A |_. B |\n| ???? | x |"
}
tables.each do |name, src|
  md = c.convert(src)
  tx = Redmine::WikiFormatting.to_html('textile', src)
  cm = Redmine::WikiFormatting.to_html('common_mark', md)
  check "table shape: #{name}", tshape.(tx) == tshape.(cm) && tshape.(tx).any?, "#{md.inspect} => #{tshape.(cm).inspect} vs #{tshape.(tx).inspect}"
end
mlh = Redmine::WikiFormatting.to_html('common_mark', c.convert(tables['multi-line cells']))
check 'later header row becomes bold', mlh.include?('<strong>Feature two</strong>'), mlh
check 'column alignment only when all body cells agree', !mlh.include?('text-align'), mlh
mlm = c.convert(tables['multi-line cells'])
check 'table source has no padding runs', mlm.lines.none? {|l| l.start_with?('|') && l.include?('   ')}, mlm
qth = Redmine::WikiFormatting.to_html('common_mark', c.convert(tables['table in a > quote']))
check 'table in a quote stays inside the blockquote', qth =~ %r{<blockquote>\s*<table>}m, qth
alh = Redmine::WikiFormatting.to_html('common_mark', c.convert("|_. Item |_. Qty |\n| a |>. 1 |\n| b |>. 2 |"))
check 'column alignment kept when all body cells agree', alh.include?('text-align: right') || alh.include?('align="right"'), alh
s.get '/settings/plugin/redmine_project_text_format'
check 'plugin settings page shows Pandoc status', s.response.body.include?('Pandoc found'), s.response.status

# --- text-format endpoint (1.0.3, Q72 to Q74): GET /projects/:id/text_format.json
Setting.rest_api_enabled = '1'
ft = mkproject('fmtt', 'textile')
fc = mkproject('fmtc', 'common_mark')
fn = mkproject('fmtn', 'textile'); fn.update_column(:text_formatting, nil)
fp = mkproject('fmtp', 'textile'); fp.update_column(:is_public, false)
fa = mkproject('fmta', 'common_mark'); fa.update_column(:status, Project::STATUS_ARCHIVED)
api_user = User.new(firstname: 'Api', lastname: 'Reader', mail: 'api.reader@example.com')
api_user.login = 'apireader'; api_user.password = api_user.password_confirmation = 'sandbox-pass-456'
api_user.save!
key = api_user.api_key
api = ->(path, k = key, accept = 'json') do
  a = ActionDispatch::Integration::Session.new(Rails.application)
  a.host! 'sandbox.local'
  a.get "#{path}.#{accept}", headers: (k ? {'X-Redmine-API-Key' => k} : {})
  a.response
end
r = api.call('/projects/fmtt/text_format')
j = (JSON.parse(r.body) rescue {})
check 'endpoint: Textile project', r.status == 200 && j == {'project' => {'id' => ft.id, 'identifier' => 'fmtt', 'text_formatting' => 'textile'}}, "#{r.status} #{r.body}"
r = api.call("/projects/#{fc.id}/text_format")
check 'endpoint: CommonMark project, by numeric id', r.status == 200 && (JSON.parse(r.body)['project']['text_formatting'] rescue nil) == 'common_mark', "#{r.status} #{r.body}"
r = api.call('/projects/fmtn/text_format')
check 'endpoint: no own value gives the global format', r.status == 200 && (JSON.parse(r.body)['project']['text_formatting'] rescue nil) == 'textile', "#{r.status} #{r.body}"
r = api.call('/projects/fmtt/text_format', key, 'xml')
check 'endpoint: XML too', r.status == 200 && r.body.include?('<text_formatting>textile</text_formatting>'), "#{r.status} #{r.body[0, 200]}"
r = api.call('/projects/fmtt/text_format', nil)
check 'endpoint: anonymous on a public project', r.status == 200, "#{r.status} #{r.body[0, 200]}"
r = api.call('/projects/fmtp/text_format')
check 'endpoint: private project, not a member: 403', r.status == 403, "#{r.status} #{r.body[0, 200]}"
r = api.call('/projects/fmtp/text_format', nil)
check 'endpoint: private project, anonymous: 401', r.status == 401, "#{r.status} #{r.body[0, 200]}"
Member.create!(project: fp, principal: api_user, roles: [Role.givable.first])
r = api.call('/projects/fmtp/text_format')
check 'endpoint: private project, member: 200', r.status == 200 && r.body.include?('"textile"'), "#{r.status} #{r.body[0, 200]}"
r = api.call('/projects/fmta/text_format')
check 'endpoint: archived project: 404', r.status == 404, "#{r.status} #{r.body[0, 200]}"
r = api.call('/projects/no-such-project/text_format')
check 'endpoint: unknown project: 404', r.status == 404, "#{r.status} #{r.body[0, 200]}"
Setting.rest_api_enabled = '0'
r = api.call('/projects/fmtp/text_format')
check 'endpoint: REST disabled, API key not accepted: 403 (Redmine standard)', r.status == 403, "#{r.status} #{r.body[0, 200]}"
Setting.rest_api_enabled = '1'

# --- rake task
ok = system('bin/rake redmine_project_text_format:convert project=tcopy dryrun=1 RAILS_ENV=production > /tmp/rake.out 2>&1')
out = File.read('/tmp/rake.out')
check 'rake dry run exits 0', ok, out.lines.last(5).join
check 'rake dry run printed report', out.include?('"mode": "dryrun"'), out.lines.last(3).join

# --- convert_all (Q35)
ok = system('bin/rake redmine_project_text_format:convert_all dryrun=1 csv=/tmp/all.csv RAILS_ENV=production > /tmp/rake_all.out 2>&1')
out = File.read('/tmp/rake_all.out')
check 'convert_all dry run exits 0', ok, out.lines.last(5).join
check 'convert_all dry run wrote a CSV', File.exist?('/tmp/all.csv') && File.read('/tmp/all.csv').lines.size > 100
check 'convert_all dry run changed nothing', Project.where(text_formatting: 'textile').count > 0
ok = system('bin/rake redmine_project_text_format:convert_all RAILS_ENV=production > /tmp/rake_all2.out 2>&1')
out = File.read('/tmp/rake_all2.out')
check 'convert_all exits 0', ok, out.lines.last(5).join
left = Project.where(status: [1, 5]).select {|x| RedmineProjectTextFormat.format_for(x) == 'textile' }
check 'convert_all left no Textile project', left.empty?, left.map(&:identifier).inspect

# --- converter on real samples (optional)
samples = File.exist?('/sandbox/samples.json') ? JSON.parse(File.read('/sandbox/samples.json')) : []
if samples.any?
conv = RedmineProjectTextFormat::Converter.new
texts = samples.map {|x| x[2]}
t0 = Time.now
out = conv.convert_many(texts)
secs = Time.now - t0
pc = RedmineProjectTextFormat::ProjectConverter.new(t)
sims = texts.each_with_index.map {|tx, i| pc.send(:similarity, tx, out[i]) }
buckets = {'>=0.98' => 0, '0.9-0.98' => 0, '0.7-0.9' => 0, '<0.7' => 0}
sims.each {|x| buckets[x >= 0.98 ? '>=0.98' : x >= 0.9 ? '0.9-0.98' : x >= 0.7 ? '0.7-0.9' : '<0.7'] += 1 }
puts "info: real samples: #{texts.size} texts, #{texts.sum(&:bytesize)} bytes, batched in #{secs.round(1)} s = #{(secs * 1000 / texts.size).round(1)} ms/text"
puts "info: similarity buckets #{buckets.inspect}, mean #{(sims.sum / sims.size).round(3)}"
low = sims.each_with_index.sort_by(&:first).first(8)
low.each {|x, i| puts "info: low #{samples[i][0]} ##{samples[i][1]} #{x.round(2)} #{samples[i][2].bytesize} bytes" }
t1 = Time.now
texts.first(50).each {|tx| conv.convert(tx) }
puts "info: one-by-one: #{((Time.now - t1) * 1000 / 50).round(1)} ms/text"
end

puts "RESULT pass=#{$pass} fail=#{$fail}"
