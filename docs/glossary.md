# Glossary

One name for each thing, everywhere it shows: a panel, the extension that brings it, its Settings section and its tab
carry the same name. Ids (`kelp.git`, `git.changes`, the `git` section) never change; only the shown names do.
Keys are written as macOS writes them: ⌃ ⌥ ⇧ ⌘, never "Ctrl+G". A field's name in a sheet has no colon, as in Settings.

## The window

| Area | English | Russian | Notes |
| --- | --- | --- | --- |
| Left column | Sidebar | Боковая панель | Projects, their chats and agents |
| A folder in the sidebar | Project | Проект | Section header "Projects" / «Проекты» |
| Agents without a project | Chats | Чаты | Its own sidebar row |
| What's on screen for one project | Workspace | Рабочая область | One row in the sidebar, one folder |
| Screen that holds several | Group | Группа | New Group, ⇧⌘N |
| Right column | Inspector | Инспектор | Holds the panels below; Show Inspector, ⌘E |
| A pane's tabs | Tab | Вкладка | Session, file, diff, page |
| Short message in the corner | Banner | Баннер | Errors and confirmations, never an alert |
| ⌘P | Open Quickly | Быстрое открытие | Files, commands with `>` |
| An empty workspace | Start page | Стартовая страница | Its list: "Open" / «Открыть» |

## Panels and their extensions

| Panel (= extension = Settings section) | English | Russian | Id |
| --- | --- | --- | --- |
| Changes, commits, branches, the graph | Source Control | Контроль версий | `kelp.git`, panel `git.changes`, section `git` |
| Issues and pull requests | Issues & Pull Requests | Задачи и pull request'ы | `kelp.issues`, panel `issues` |
| Workflow runs | CI Runs | Запуски CI | panel `ci` |
| File tree and search | Files | Файлы | `kelp.files` (extension: Files & Editor / Файлы и редактор) |
| What agents made | Artifacts | Артефакты | panel `artifacts` |
| CPU and memory | Activity | Активность | `kelp.activity` |
| Sessions and terminals | Agents & Terminals | Агенты и терминалы | `kelp.agents` (Settings section: Agents / Агенты) |
| Web pages | Browser | Браузер | `kelp.browser` |
| Agents on a schedule | Routines | Рутины | `kelp.routines` |

## Other places

| Thing | English | Russian |
| --- | --- | --- |
| Tokens and cost by agent | Usage | Расход |
| What needs you, what finished and what works, in every project; the day and the week | Agents Overview | Обзор агентов |
| Past Claude Code and Codex conversations | Session History | История сессий |
| Agents to install | Agent Catalog | Каталог агентов |
| Shared extensions | Library (Settings › Extensions) | Библиотека |
| How much of a plan is used | Plan limits | Лимиты плана |
| Agents waiting for an answer | Needs You | Ждут вас |
| The title-bar cup | Keep Mac Awake | Не давать Mac засыпать |
