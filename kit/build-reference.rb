# Regenerates plugins/ticket-to-ship/skills/setup/reference/*.md from the files in kit/.
# The plugin ships Markdown only, so each kit file becomes a Markdown spec with the file in a fence.
# Run from the repository root:  ruby kit/build-reference.rb
require 'fileutils'

ROOT = File.expand_path('..', __dir__)
KIT  = File.join(ROOT, 'kit')
OUT  = File.join(ROOT, 'plugins/ticket-to-ship/skills/setup/reference')

PH = {
  '__APP_NAME__' => 'The app or project name, e.g. `Acme Shop`.',
  '__JIRA_PROJECT__' => 'The Jira project key, e.g. `APP`.',
  '__ARTIFACT_PATH__' => 'The file the build step produces, e.g. `build/app-debug.apk` or `dist.zip`.',
  '__ONE_LINE_DESCRIPTION__' => 'One line on what the project is, e.g. `a React web shop for handmade goods`.',
  '__PROTECTED_PATHS_IN_WORDS__' => 'The protected paths from `paths.protected`, in words.',
  '__PROJECT_SPECIFIC_RULES__' => 'Short project rules (style, frameworks, things never to touch). Several bullets are fine.',
  '__CHECK_CMD__' => 'The check script path from `commands.check`, e.g. `tools/ci_check.sh`.',
  '__TEST_CMD__' => 'The test script path from `commands.test`.',
  '__DEFAULT_BRANCH__' => 'The default branch, e.g. `main`.',
  '# __TOOLCHAIN_SETUP__' => 'Steps that install the language toolchain (e.g. `actions/setup-node@v4` + `npm ci`). Same in every file that has it.',
  '# __BUILD_STEPS__' => 'Steps that make the test build, producing `build.artifact`.',
}.freeze

FILES = [
  ['config.md', '.github/ticket-to-ship.yml', 'yaml',
   'The configuration every workflow reads at run time: Jira project and statuses, the check and test commands, protected and test paths, models per agent, size routing and flow limits. Fill it from what you learned about the repository. Ask the user before changing the model or flow defaults.'],
  ['helpers-t2s.md', '.github/scripts/t2s.sh', 'bash',
   'Shared helpers: config reading, model routing, patch hand-off between jobs, and the protected-path and test-only guards. Write it unchanged and make it executable.'],
  ['helpers-jira.md', '.github/scripts/jira.sh', 'bash',
   'Jira helpers. Write it unchanged and make it executable. The Jira site, email and token come from the repository secrets at run time.'],
  ['action-slack.md', '.github/actions/slack/action.yml', 'yaml',
   "A small local action that sends one Slack message through Slack's official action, to the user's DM or the configured channel. Write it unchanged."],
  ['workflow-ticket.md', '.github/workflows/ticket.yml', 'yaml',
   'The entry workflow. Jira sends `repository_dispatch` with a key and a stage; it runs the BA stage (refine) or the Dev → QA → PR → Review + Build stage (build). Write it unchanged.'],
  ['workflow-agent-ba.md', '.github/workflows/agent-ba.yml', 'yaml',
   'The BA agent (read-only). Write it unchanged.'],
  ['workflow-agent-dev.md', '.github/workflows/agent-dev.yml', 'yaml',
   'The Dev agent. Replace the toolchain placeholder with the same setup steps as in `build.yml`.'],
  ['workflow-agent-qa.md', '.github/workflows/agent-qa.yml', 'yaml',
   'The QA agent (test files only). Replace the toolchain placeholder with the same setup steps as in `build.yml`.'],
  ['workflow-agent-review.md', '.github/workflows/agent-review.yml', 'yaml',
   'The review agent (read-only). Write it unchanged.'],
  ['workflow-build.md', '.github/workflows/build.yml', 'yaml',
   'The check and test build. Called by `ticket.yml`, and also runs on pushes, pull requests and by hand. Fill in the toolchain and build steps for this stack.'],
  ['workflow-release-notes.md', '.github/workflows/release-notes.yml', 'yaml',
   'Manual workflow: user-facing release notes and a draft GitHub release. Write it unchanged.'],
  ['workflow-pm-report.md', '.github/workflows/pm-report.yml', 'yaml',
   'Weekly PM report to Slack (schedule and manual). Write it unchanged; ask the user whether they want the schedule.'],
  ['helpers-board.md', '.github/scripts/board.py', 'python',
   'The board builder for the dashboard (standard library only, no AI). Write it unchanged and make it executable.'],
  ['workflow-board.md', '.github/workflows/board.yml', 'yaml',
   'Keeps the pinned "ticket-to-ship board" issue up to date. Write it unchanged; uncomment the schedule only if the user wants a regular refresh.'],
  ['workflow-selftest.md', '.github/workflows/selftest.yml', 'yaml',
   'Manual self-test of every secret and setting. Write it unchanged; setup runs it after the push.'],
  ['prompt-ba.md', '.github/claude/ba.md', 'markdown', 'The BA agent prompt. Write it unchanged.'],
  ['prompt-dev.md', '.github/claude/dev.md', 'markdown', 'The Dev agent prompt. Fill in the placeholders.'],
  ['prompt-qa.md', '.github/claude/qa.md', 'markdown', 'The QA agent prompt. Fill in the test command.'],
  ['prompt-review.md', '.github/claude/review.md', 'markdown', 'The review agent prompt. Write it unchanged.'],
  ['prompt-release.md', '.github/claude/release.md', 'markdown', 'The release-notes agent prompt. Write it unchanged.'],
  ['prompt-pm.md', '.github/claude/pm.md', 'markdown', 'The PM agent prompt. Write it unchanged.'],
].freeze

FileUtils.mkdir_p(OUT)
FILES.each do |name, target, lang, intro|
  body = File.read(File.join(KIT, target))
  used = PH.keys.select { |k| body.include?(k) }
  md = +"# `#{target}`\n\n#{intro}\n\n"
  if used.any?
    md << "| Placeholder | Replace with |\n|---|---|\n"
    used.each { |k| md << "| `#{k}` | #{PH[k]} |\n" }
    md << "\n"
  else
    md << "No placeholders.\n\n"
  end
  md << "Write everything inside the fence below to `#{target}`, exactly.\n\n"
  md << "````#{lang}\n#{body.chomp}\n````\n"
  File.write(File.join(OUT, name), md)
  puts "wrote #{name}"
end
