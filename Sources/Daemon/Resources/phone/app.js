import * as kelp from './js/api.js';
import { webLink } from './js/links.js';
import * as inRussian from './js/russian.js';

// An iPhone keeps a Home Screen app's data apart from Safari's: pairing in Safari pairs Safari alone.
// An iPad's Safari names itself a Mac: it has a touch screen, which a Mac hasn't.
const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
// A tablet or a computer's browser: the list stays beside the agent, as Mail lays them out (app.css, the same width).
const wide = matchMedia('(min-width: 768px)');
// A keyboard with a pointer: Return sends, Shift-Return starts a new line. ⌘Return sends from any keyboard.
const keyboard = matchMedia('(pointer: fine)');
const standalone = matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;

// The pairing link's code. It leaves the address when it is used (`forget`), and is kept nowhere.
const codeIn = text => text.match(/#pair=([^\s#]+)$/)?.[1];
const forget = () => history.replaceState(null, '', location.pathname);
/** An address's part as it was typed: a stray % in it stays as it is. */
const decoded = text => { try { return decodeURIComponent(text); } catch { return text; } };

// Every string the page shows, in one place for translation: English, and Russian where the phone speaks it.
const many = (n, thing) => `${n} ${thing}${n === 1 ? '' : 's'}`;
const EN = {
  connecting: 'Connecting to your Mac…',
  scanAgain: standalone
    ? "On your Mac open Kelp › Settings › Phone and scan the code with this phone's camera. On the page that opens tap Copy Pairing Link, then come back and paste it here."
    : 'Open Kelp on your Mac, go to Settings › Phone and scan the code again.',
  install: 'Keep Kelp on the Home Screen: only from there can it tell you when an agent needs you.',
  steps: ['Tap Copy Pairing Link.', 'Tap Share, then Add to Home Screen.', 'Open Kelp from the Home Screen and tap Paste Pairing Link if it asks.'],
  copyLink: 'Copy Pairing Link', copied: 'Copied. Now add Kelp to the Home Screen.', here: 'Use It in Safari Instead',
  paste: 'Paste Pairing Link', link: 'Pairing link', connect: 'Connect', badLink: "That isn't a pairing link.",
  otherAddress: 'Open the pairing link at its own address. Add that page to the Home Screen to use it there.',
  pairStorage: 'The browser could not save the pairing. Check its storage and try again.',
  updateMac: 'Update Kelp on your Mac, then scan a new pairing code.',
  cantReach: mac => `${mac || 'Your Mac'} is asleep or offline. Trying again…`,
  phoneOffline: 'This phone is offline.',
  failed: mac => `Can't reach ${mac || 'your Mac'}.`,
  readFailed: "Couldn't load the conversation.", readRetrying: "Couldn't load the conversation. Trying again…",
  retry: 'Retry',
  empty: mac => `No agents are running on ${mac || 'your Mac'}.`,
  status: {
    waiting: 'Asks', working: 'Working', done: 'Done', error: 'Failed',
    idle: 'Idle', hibernated: 'Paused', exited: 'Exited',
  },
  now: 'now',
  unread: 'unread',
  allow: 'Allow',
  deny: 'Deny',
  notNow: 'Not Now',
  changed: 'The question changed. Check it and answer again.',
  // What a permission asks, as the Mac's card titles it, from Kelp's question ("Allow rm -rf node_modules?",
  // "Allow editing App.swift?"). A tool's bare name stays in it.
  allowTo: {
    run: 'Allow this command?', delete: 'Allow deleting?', edit: 'Allow editing?', write: 'Allow writing?',
    read: 'Allow reading?', fetch: 'Allow fetching?', search: 'Allow a web search?', change: 'Allow this change?',
    routine: 'Allow this routine?', machine: 'Make this machine?', plan: 'Start with this plan?',
  },
  allowTool: tool => `Allow ${tool}?`,
  // What the Mac says by itself, in English: a whole sentence of its own, and a line of a conversation.
  sentence: text => text, note: text => text,
  merge: 'Merge', runAgain: 'Run Again', stop: 'Stop', archive: 'Archive',
  mergeThis: checks => `Merge this pull request? ${checks ? `${checks[0]} of ${checks[1]} checks passed.` : 'No checks.'}`,
  rerunThis: 'Run the failed checks again?',
  stopThis: inTurn => `Stop this chat?${inTurn ? ' It is in the middle of a turn.' : ''}`,
  archiveThis: 'Archive this workspace? Its branch is merged and nothing is uncommitted.',
  answer: 'Answer', orType: 'Or type an answer',
  ofQuestions: (n, all) => `${n} of ${all} · `, previous: 'Back', nextOne: 'Next',
  held: 'Goes in when this turn ends', heldOver: 'Not sent yet', sendNow: 'Send Now', takeBack: 'Take Back',
  quiet: { hibernated: 'paused', exited: 'ended', idle: 'idle', done: 'done' },
  more: (n, kinds) => `${n} more: ${kinds}`,
  fewer: 'Show Fewer',
  filesChanged: n => `${n} ${n === 1 ? 'file' : 'files'} changed`, files: n => `${n} ${n === 1 ? 'file' : 'files'}`,
  changes: 'Changes', reading: 'Reading the changes…', noChanges: 'No Changes', changesFailed: "Couldn't Read the Changes",
  binary: 'Not a text file.', large: 'Too large to show here.',
  checks: ({ passed, failed, pending }) => {
    const all = passed + failed + pending;
    return !all ? '' : failed ? `${failed} of ${all} checks failed` : `${passed} of ${all} checks passed`;
  },
  into: branch => `into ${branch}`, merged: 'Merged', closed: 'Closed',
  heldBy: { draft: 'a draft', conflicts: 'has conflicts', behind: 'behind its base branch', blocked: 'GitHub holds the merge' },
  mergeAsk: 'Merge…', mergePull: (n, branch) => `Merge #${n} into ${branch}?`,
  mergeWays: { squash: 'Squash and Merge', merge: 'Create a Merge Commit', rebase: 'Rebase and Merge' },
  rename: 'Rename…', renameChat: 'Rename Chat', markUnread: 'Mark as Unread', closeChat: 'Close Chat…', closeYes: 'Close Chat',
  closeAsk: (name, working) => `Close “${name}”?${working ? ' It is working: what it does now stops.' : ''}`,
  showTerminal: 'Show Terminal', showTalk: 'Show Conversation', screenFailed: "Couldn't read its terminal.",
  translateTo: language => `Translate to ${language}`, onYourMac: 'Done on your Mac', openKelp: 'Open Kelp on your Mac first.',
  notTranslated: {
    closed: 'Not translated: Kelp is closed on your Mac.', failed: "Your Mac couldn't translate this.",
    language: "Your Mac doesn't have this language yet. Open this chat there to get it.",
  },
  keyNames: { up: 'Up', down: 'Down', enter: 'Return' },
  tabs: 'Browser Tabs', tabsOn: mac => `Tabs on ${mac || 'Your Mac'}`, noTabs: 'No Tabs Open',
  openLink: mac => `Open a link on ${mac || 'your Mac'}`, pasteLink: 'Paste', goLink: 'Open', noLink: "This isn't a web address.",
  openedOn: mac => `Opened on ${mac || 'your Mac'}`, spaceTabs: { pinned: 'Pinned', open: 'Open' },
  panels: 'Panels', refresh: 'Refresh', nothingHere: 'Nothing Here', listFailed: "Couldn't Run the List's Command",
  running: "Running the list's command…", firstRows: (n, all) => `The first ${n} of ${all}`,
  doTo: (action, row) => `${action} ${row}?`, runsOnMac: command => `Runs on your Mac: ${command}`,
  stillRunning: 'Still running on your Mac.',
  messageTo: name => `Message ${name}`,
  recommended: 'Recommended',
  planCount: (n, all) => `${n} of ${all}`,
  stepFailed: 'Failed', stepWords: { read: 'Read', edited: 'Edited', ran: 'Ran', searched: 'Searched', opened: 'Opened' },
  notRun: { denied: 'Denied', skipped: 'Skipped' },
  // A run of steps in one line, as the Mac's chat says it.
  deeds: {
    searched: n => `searched for ${many(n, 'pattern')}`, read: n => `read ${many(n, 'file')}`,
    edited: (n, names) => `edited ${names || many(n, 'file')}`, ran: n => `ran ${many(n, 'command')}`,
    artifacts: n => `used ${many(n, 'artifact')}`, agents: n => `started ${many(n, 'agent')}`, tools: n => `used ${many(n, 'tool')}`,
    wants: (n, names) => `wants to edit ${names || many(n, 'file')}`, wantsRun: n => `wants to run ${many(n, 'command')}`,
  },
  connected: 'Connected, sealed end to end',
  outOfReach: "Can't reach it. Trying again…",
  failedLead: 'Failed:',
  limitLead: 'Limit:',
  limitShort: (kind, resets) => kind + (resets ? `, resets ${resets}` : ''),
  limitWord: kind => `Hit its ${kind} limit`,
  failing: (why, times) => `Request failed${times > 1 ? ` ${times} times` : ''}: ${why}`,
  again: time => (time ? `Trying again in ${time}` : 'Trying again'),
  counts: { waiting: n => (n === 1 ? 'needs you' : 'need you'), working: () => 'working' },
  // A limit's window beside its meter, as the sidebar's foot says it.
  windows: { 18000: '5h', 86400: 'day', 604800: 'wk', 2592000: 'mo' },
  chats: 'Chats',
  session: 'This Session',
  sessionHint: words => `This Session allows ${words} until this chat ends.`,
  // Two chats or more of a project asking the same: one card answers them all.
  verbs: { run: 'run', edit: 'edit', write: 'write', read: 'read', fetch: 'open', search: 'search the web for', use: 'use', merge: 'merge',
    rerun: 'run again', stop: 'stop', archive: 'archive', change: 'change', routine: 'make the routine', machine: 'make the machine',
    plan: 'start with the plan' },
  same: (n, verb) => `${n} chats ask to ${verb}`,
  nChats: n => (n === 1 ? '1 chat' : `${n} chats`),
  wantsTo: (verb, what) => `wants to ${verb} ${what}`,
  overview: 'Agents Overview', askOrStart: 'Ask or start something', overviewAsks: 'Agents Overview needs you',
  away: time => `While you were away · ${time}`,
  oneByOne: 'One by One', denyAll: 'Deny All', allowAll: 'Allow All',
  planMore: n => `${n} more`,
  newChat: 'New Chat', project: 'Project', agentKind: 'Agent', whatToDo: 'What should it do?', startIt: 'Start',
  notStarted: "The Mac didn't start it.",
  addTask: 'Add to Tasks', taskAdded: 'Added to the inbox.', openTasks: 'Tasks', runTask: name => `Do with ${name}`,
  taskStates: { working: 'working', waiting: 'asks you', done: 'to review', idle: 'to review', error: 'failed', paused: 'paused' },
  limit: (kind, resets) => `Hit its ${kind} limit.` + (resets ? ` Resets ${resets}.` : ''),
  continues: time => ` Continues at ${time}.`,
  ended: 'This agent has ended.',
  unreadable: "Kelp can't show this agent's conversation.",
  newBelow: n => `↓ ${n} new`,
  copy: 'Copy',
  message: 'Message',
  send: 'Send', photo: 'Photo', removePhoto: 'Remove Photo',
  quickContinue: ['Continue', 'continue'],
  quickGood: ['Looks Good, Go On', 'Looks good, go on'],
  back: 'Agents',
  menu: 'Menu',
  thisPhone: 'This Phone',
  close: 'Close',
  done: 'Done',
  pushAsks: 'Asks or fails', pushWhen: 'An agent needs you to go on',
  pushFinishes: 'Finishes', finishWhen: 'An agent is done and you are away',
  pushBlocked: 'Blocked. Allow notifications for Kelp in the Settings app, then come back.',
  pushUnavailable: 'Not available in this browser.',
  pushFailed: "Couldn't change notifications. Try again.",
  pushRenew: 'Your Mac changed its notification key. Turn notifications on again.',
  addToHome: 'For notifications Kelp has to be on the Home Screen, paired there: scan the code in Kelp › Settings › Phone again and follow the steps.',
  disconnect: 'Disconnect This Phone…',
  disconnectAsk: mac => `Disconnect this phone from ${mac || 'your Mac'}? To connect again, scan a new code in Kelp.`,
  disconnectYes: 'Disconnect',
  cancel: 'Cancel',
  pick: 'Choose an agent on the left',
  units: { m: 'm', h: 'h', d: 'd' },
};
const one = n => n % 10 === 1 && n % 100 !== 11;
const few = n => n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14);
const things = (n, ...forms) => `${n} ${forms[one(n) ? 0 : few(n) ? 1 : 2]}`;
const was = (n, single, several, ...forms) => `${one(n) ? single : several} ${things(n, ...forms)}`;
const RU = {
  connecting: 'Подключение к вашему Mac…',
  scanAgain: standalone
    ? 'На Mac откройте Kelp › Настройки › Телефон и наведите на код камеру этого телефона. На открывшейся странице нажмите «Скопировать ссылку для подключения», вернитесь сюда и вставьте её.'
    : 'Откройте Kelp на Mac, зайдите в Настройки › Телефон и отсканируйте код ещё раз.',
  install: 'Держите Kelp на экране «Домой»: только оттуда он сможет сообщить, что агенту нужны вы.',
  steps: ['Нажмите «Скопировать ссылку для подключения».', 'Нажмите «Поделиться», затем «На экран „Домой“».', 'Откройте Kelp с экрана «Домой» и, если он попросит, нажмите «Вставить ссылку для подключения».'],
  copyLink: 'Скопировать ссылку для подключения', copied: 'Скопировано. Теперь добавьте Kelp на экран «Домой».', here: 'Остаться в Safari',
  paste: 'Вставить ссылку для подключения', link: 'Ссылка для подключения', connect: 'Подключить', badLink: 'Это не ссылка для подключения.',
  otherAddress: 'Откройте ссылку по указанному в ней адресу. Добавьте эту страницу на экран «Домой», чтобы пользоваться ею там.',
  pairStorage: 'Браузеру не удалось сохранить привязку. Проверьте хранилище браузера и попробуйте ещё раз.',
  updateMac: 'Обновите Kelp на Mac и отсканируйте новый код.',
  cantReach: mac => `${mac || 'Ваш Mac'} спит или не в сети. Пробую ещё раз…`,
  phoneOffline: 'Этот телефон не в сети.',
  failed: mac => `Нет связи с ${mac || 'вашим Mac'}.`,
  readFailed: 'Не удалось загрузить переписку.', readRetrying: 'Не удалось загрузить переписку. Пробую ещё раз…',
  retry: 'Повторить',
  empty: mac => `На ${mac || 'вашем Mac'} не работает ни один агент.`,
  status: {
    waiting: 'Спрашивает', working: 'Работает', done: 'Готово', error: 'Ошибка',
    idle: 'Свободен', hibernated: 'На паузе', exited: 'Завершён',
  },
  now: 'сейчас',
  unread: 'не прочитано',
  allow: 'Разрешить',
  deny: 'Запретить',
  notNow: 'Не сейчас',
  changed: 'Вопрос изменился. Посмотрите его и ответьте ещё раз.',
  allowTo: {
    run: 'Разрешить эту команду?', delete: 'Разрешить удаление?', edit: 'Разрешить правку?', write: 'Разрешить запись?',
    read: 'Разрешить чтение?', fetch: 'Разрешить загрузку?', search: 'Разрешить поиск в сети?', change: 'Разрешить это изменение?',
    routine: 'Разрешить эту рутину?', machine: 'Создать эту машину?', plan: 'Начать по этому плану?',
  },
  allowTool: tool => `Разрешить ${tool}?`,
  sentence: inRussian.sentence, note: inRussian.note,
  merge: 'Влить', runAgain: 'Запустить снова', stop: 'Остановить', archive: 'В архив',
  mergeThis: checks => `Влить этот пул-реквест? ${checks ? `Проверок прошло: ${checks[0]} из ${checks[1]}.` : 'Проверок нет.'}`,
  rerunThis: 'Запустить упавшие проверки снова?',
  stopThis: inTurn => `Остановить этот чат?${inTurn ? ' Агент посреди хода.' : ''}`,
  archiveThis: 'Убрать эту рабочую область в архив? Её ветка влита, незакоммиченного нет.',
  answer: 'Ответить', orType: 'Или напишите ответ',
  ofQuestions: (n, all) => `${n} из ${all} · `, previous: 'Назад', nextOne: 'Далее',
  held: 'Уйдёт, когда агент закончит', heldOver: 'Ещё не отправлено', sendNow: 'Отправить сейчас', takeBack: 'Вернуть',
  quiet: { hibernated: 'на паузе', exited: 'завершён', idle: 'свободен', done: 'готово' },
  more: (n, kinds) => `Ещё ${n}: ${kinds}`,
  fewer: 'Свернуть',
  filesChanged: n => `Изменено файлов: ${n}`, files: n => `файлов: ${n}`,
  changes: 'Изменения', reading: 'Читаю изменения…', noChanges: 'Изменений нет', changesFailed: 'Не удалось прочитать изменения',
  binary: 'Не текстовый файл.', large: 'Слишком большой, чтобы показать здесь.',
  checks: ({ passed, failed, pending }) => {
    const all = passed + failed + pending;
    return !all ? '' : failed ? `Не прошли проверки: ${failed} из ${all}` : `Прошли проверки: ${passed} из ${all}`;
  },
  into: branch => `в ${branch}`, merged: 'Влит', closed: 'Закрыт',
  heldBy: { draft: 'черновик', conflicts: 'есть конфликты', behind: 'отстал от основной ветки', blocked: 'GitHub не даёт влить' },
  mergeAsk: 'Влить…', mergePull: (n, branch) => `Влить #${n} в ${branch}?`,
  mergeWays: { squash: 'Сжать и влить', merge: 'Создать коммит слияния', rebase: 'Перебазировать и влить' },
  rename: 'Переименовать…', renameChat: 'Название чата', markUnread: 'Отметить непрочитанным', closeChat: 'Закрыть чат…', closeYes: 'Закрыть чат',
  closeAsk: (name, working) => `Закрыть «${name}»?${working ? ' Агент работает: то, что он делает сейчас, прервётся.' : ''}`,
  showTerminal: 'Показать терминал', showTalk: 'Показать переписку', screenFailed: 'Не удалось прочитать терминал.',
  translateTo: language => `Переводить на ${language.toLowerCase()}`, onYourMac: 'Переводит ваш Mac', openKelp: 'Сначала откройте Kelp на вашем Mac.',
  notTranslated: {
    closed: 'Без перевода: Kelp на вашем Mac закрыт.', failed: 'Вашему Mac не удалось это перевести.',
    language: 'На вашем Mac ещё нет этого языка. Откройте там этот чат, чтобы его загрузить.',
  },
  keyNames: { up: 'Вверх', down: 'Вниз', enter: 'Ввод' },
  tabs: 'Вкладки браузера', tabsOn: mac => `Вкладки: ${mac || 'ваш Mac'}`, noTabs: 'Нет открытых вкладок',
  openLink: mac => `Открыть ссылку: ${mac || 'ваш Mac'}`, pasteLink: 'Вставить', goLink: 'Открыть', noLink: 'Это не адрес сайта.',
  openedOn: mac => `Открыто: ${mac || 'ваш Mac'}`, spaceTabs: { pinned: 'Закреплённые', open: 'Открытые' },
  panels: 'Панели', refresh: 'Обновить', nothingHere: 'Здесь пусто', listFailed: 'Не удалось выполнить команду списка',
  running: 'Выполняю команду списка…', firstRows: (n, all) => `Первые ${n} из ${all}`,
  doTo: (action, row) => `${action}: ${row}?`, runsOnMac: command => `Выполнится на вашем Mac: ${command}`,
  stillRunning: 'Ещё выполняется на вашем Mac.',
  messageTo: name => `Сообщение для ${name}`,
  recommended: 'Рекомендуется',
  planCount: (n, all) => `${n} из ${all}`,
  stepFailed: 'Ошибка', stepWords: { read: 'Прочитал', edited: 'Изменил', ran: 'Выполнил', searched: 'Искал', opened: 'Открыл' },
  notRun: { denied: 'Отклонено', skipped: 'Пропущено' },
  deeds: {
    searched: n => was(n, 'выполнен', 'выполнено', 'поиск', 'поиска', 'поисков'),
    read: n => was(n, 'прочитан', 'прочитано', 'файл', 'файла', 'файлов'),
    edited: (n, names) => (names ? `изменено: ${names}` : was(n, 'изменён', 'изменено', 'файл', 'файла', 'файлов')),
    ran: n => was(n, 'выполнена', 'выполнено', 'команда', 'команды', 'команд'),
    artifacts: n => was(n, 'использован', 'использовано', 'артефакт', 'артефакта', 'артефактов'),
    agents: n => was(n, 'запущен', 'запущено', 'агент', 'агента', 'агентов'),
    tools: n => was(n, 'использован', 'использовано', 'инструмент', 'инструмента', 'инструментов'),
    wants: (n, names) => `хочет изменить ${names || things(n, 'файл', 'файла', 'файлов')}`,
    wantsRun: n => `хочет выполнить ${things(n, 'команду', 'команды', 'команд')}`,
  },
  connected: 'Подключено, зашифровано от начала до конца',
  outOfReach: 'Нет связи. Пробую ещё раз…',
  failedLead: 'Ошибка:',
  limitLead: 'Лимит:',
  limitShort: (kind, resets) => [inRussian.limit(kind), resets && `сбросится ${resets}`].filter(Boolean).join(', ') || 'исчерпан',
  limitWord: kind => ['Упёрся в лимит', inRussian.limit(kind)].filter(Boolean).join(': '),
  failing: (why, times) => `Запрос не удался${times > 1 ? ` ${times} ${few(times) ? 'раза' : 'раз'}` : ''}: ${why}`,
  again: time => (time ? `Пробует снова через ${time}` : 'Пробует снова'),
  counts: { waiting: n => (one(n) ? 'ждёт вас' : 'ждут вас'), working: n => (one(n) ? 'работает' : 'работают') },
  windows: { 18000: '5ч', 86400: 'день', 604800: 'нед', 2592000: 'мес' },
  chats: 'Чаты',
  session: 'На этот чат',
  sessionHint: words => `«На этот чат» разрешает ${inRussian.allowance(words)} до конца этого чата.`,
  verbs: { run: 'выполнить', edit: 'изменить', write: 'записать', read: 'прочитать', fetch: 'открыть', search: 'найти в интернете', use: 'использовать', merge: 'влить',
    rerun: 'запустить снова', stop: 'остановить', archive: 'убрать в архив', change: 'изменить', routine: 'завести рутину', machine: 'создать машину',
    plan: 'начать по плану' },
  same: (n, verb) => `${n} ${few(n) ? 'чата' : 'чатов'} хотят ${verb}`,
  nChats: n => `${n} ${n % 10 === 1 && n % 100 !== 11 ? 'чат' : few(n) ? 'чата' : 'чатов'}`,
  wantsTo: (verb, what) => `хочет ${verb} ${what}`,
  overview: 'Обзор агентов', askOrStart: 'Спросите или запустите', overviewAsks: 'Обзор агентов ждёт вас',
  away: time => `Пока вас не было · ${time}`,
  oneByOne: 'По одному', denyAll: 'Запретить все', allowAll: 'Разрешить все',
  planMore: n => `Ещё ${n}`,
  newChat: 'Новый чат', project: 'Проект', agentKind: 'Агент', whatToDo: 'Что ему сделать?', startIt: 'Запустить',
  notStarted: 'Mac не запустил агента.',
  addTask: 'В задачи', taskAdded: 'Записано во «Входящие».', openTasks: 'Задачи', runTask: name => `Сделать с ${name}`,
  taskStates: { working: 'работает', waiting: 'спрашивает', done: 'на проверку', idle: 'на проверку', error: 'упал', paused: 'пауза' },
  limit: (kind, resets) => `${RU.limitWord(kind)}.` + (resets ? ` Сбросится ${resets}.` : ''),
  continues: time => ` Продолжит в ${time}.`,
  ended: 'Этот агент завершён.',
  unreadable: 'Kelp не может показать переписку этого агента.',
  newBelow: n => `↓ ${n} ${one(n) ? 'новый' : 'новых'}`,
  copy: 'Скопировать',
  message: 'Сообщение',
  send: 'Отправить', photo: 'Фото', removePhoto: 'Убрать фото',
  quickContinue: ['Продолжай', 'продолжай'],
  quickGood: ['Хорошо, продолжай', 'Хорошо, продолжай'],
  back: 'Агенты',
  menu: 'Меню',
  thisPhone: 'Этот телефон',
  close: 'Закрыть',
  done: 'Готово',
  pushAsks: 'Спрашивает или падает', pushWhen: 'Агенту нужны вы, чтобы продолжить',
  pushFinishes: 'Закончил', finishWhen: 'Агент готов, а вы не у Mac',
  pushBlocked: 'Запрещены. Разрешите уведомления для Kelp в приложении «Настройки» и вернитесь.',
  pushUnavailable: 'В этом браузере недоступно.',
  pushFailed: 'Не удалось изменить уведомления. Попробуйте ещё раз.',
  pushRenew: 'Mac сменил ключ уведомлений. Включите уведомления ещё раз.',
  addToHome: 'Для уведомлений Kelp должен быть на экране «Домой» и подключён там: отсканируйте код в Kelp › Настройки › Телефон ещё раз и следуйте шагам.',
  disconnect: 'Отключить этот телефон…',
  disconnectAsk: mac => `Отключить этот телефон от ${mac || 'вашего Mac'}? Чтобы подключить снова, отсканируйте новый код в Kelp.`,
  disconnectYes: 'Отключить',
  cancel: 'Отменить',
  pick: 'Выберите агента слева',
  units: { m: ' мин', h: ' ч', d: ' д' },
};
const russian = /^ru\b/i.test(navigator.language ?? '');
const S = russian ? RU : EN;
document.documentElement.lang = russian ? 'ru' : 'en';
kelp.on.words = S.sentence;

// A chat's state, said as Kelp's sidebar says it, by its name's ink: it asks (orange), it failed (red), it finished and
// you haven't looked (bold), it works (a light passes over it), it rests (grey). Anything else is plain.
const inkOf = a =>
  a.status === 'waiting' ? 'asks'
  : a.status === 'error' ? 'failed'
  : isNews(a) ? 'news'
  : a.status === 'working' ? 'working'
  : a.status === 'hibernated' || a.status === 'exited' ? 'quiet' : '';
const SVG = 'http://www.w3.org/2000/svg';
const markHref = kind => `/icons/marks.svg#${kind || 'idle'}`;
function iconNode(name, cls = '') {
  const svg = document.createElementNS(SVG, 'svg'), use = document.createElementNS(SVG, 'use');
  if (cls) svg.setAttribute('class', cls);
  svg.setAttribute('aria-hidden', 'true');
  use.setAttribute('href', markHref(name));
  svg.append(use);
  return svg;
}
// The logos Kelp ships (KelpKit's AgentLogos, copied into icons/agents): a one-colour one is drawn in the text's colour.
const LOGOS = {
  amp: 'amp.svg', antigravity: 'antigravity.png', claude: 'claude.svg', codex: 'codex.svg', copilot: 'copilot-mono.svg',
  cursor: 'cursor-mono.svg', gemini: 'gemini.svg', goose: 'goose-mono.svg', grok: 'grok-mono.svg', hermes: 'hermes-mono.svg',
  kilo: 'kilo-mono.svg', kimi: 'kimi-mono.svg', kiro: 'kiro.svg', opencode: 'opencode-mono.svg', openrouter: 'openrouter-mono.svg',
  qwen: 'qwen.svg',
};
/** An agent's logo, else its name's first letter on a plate; with the corner mark of its state where it has one, as
    the sidebar draws them: a dot in a ring while it asks, ! on red when it failed, ✓ in a ring when it finished and you
    haven't looked, and a plan's pie while it works through one. */
function logoNode(agent, name, ink = '', plan = null) {
  const logo = el('span', 'logo'), file = LOGOS[agent];
  if (file?.includes('-mono')) {
    const mark = el('span', 'ink');
    mark.style.setProperty('--logo', `url("/icons/agents/${file}")`);
    logo.append(mark);
  } else if (file) {
    const image = new Image();
    image.src = '/icons/agents/' + file;
    image.alt = '';
    logo.append(image);
  } else logo.append(el('span', 'letter', (name || agent || '?').slice(0, 1).toUpperCase()));
  const corner = svgNode('svg', { class: 'corner', viewBox: '0 0 11 11', 'aria-hidden': 'true' });
  corner.append(svgNode('circle', { class: 'cut', cx: 5.5, cy: 5.5, r: 5.5 }));
  if (ink === 'asks') corner.append(svgNode('circle', { class: 'ring', cx: 5.5, cy: 5.5, r: 3.9 }), svgNode('circle', { class: 'dot', cx: 5.5, cy: 5.5, r: 1.9 }));
  else if (ink === 'failed') corner.append(svgNode('circle', { class: 'dot', cx: 5.5, cy: 5.5, r: 4.3 }), svgNode('path', { d: 'M5.5 3.4v2.4M5.5 7.6h.01' }));
  else if (ink === 'news') corner.append(svgNode('circle', { class: 'ring', cx: 5.5, cy: 5.5, r: 4 }), svgNode('path', { d: 'M3.7 5.6l1.2 1.2 2.4-2.6' }));
  else if (plan) {
    const pie = pieNode(plan.filter(step => step.state === 'done').length, plan.length);
    pie.setAttribute('x', 0.9);
    pie.setAttribute('y', 0.9);
    pie.setAttribute('width', 9.2);
    pie.setAttribute('height', 9.2);
    corner.append(pie);
  }
  if (corner.childNodes.length > 1) logo.append(corner);
  return logo;
}
function svgNode(tag, attributes) {
  const node = document.createElementNS(SVG, tag);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
  return node;
}
/** A plan's share done as a pie: the ring, and the slice from twelve o'clock. */
function pieNode(done, total) {
  const pie = svgNode('svg', { class: 'pie', viewBox: '0 0 14 14', 'aria-hidden': 'true' });
  pie.append(svgNode('circle', { cx: 7, cy: 7, r: 5.6 }));
  const share = total ? Math.min(done / total, 1) : 0, turn = share * 2 * Math.PI;
  if (share >= 1) pie.append(svgNode('circle', { cx: 7, cy: 7, r: 5.6, class: 'whole' }));
  else if (share > 0) {
    const x = (7 + 5.6 * Math.sin(turn)).toFixed(2), y = (7 - 5.6 * Math.cos(turn)).toFixed(2);
    pie.append(svgNode('path', { d: `M7 7L7 1.4A5.6 5.6 0 ${share > 0.5 ? 1 : 0} 1 ${x} ${y}Z` }));
  }
  return pie;
}
/** A plan as its row says it: "3/7 · Running tests". */
const planLine = plan => {
  const done = plan.filter(step => step.state === 'done').length, now = plan.find(step => step.state === 'now');
  return [`${done}/${plan.length}`, now?.text].filter(Boolean).join(' · ');
};
const planOf = a => (Array.isArray(a?.plan) && a.plan.length && a.status === 'working' ? a.plan : null);

const VERBS = {
  deleting: 'delete', editing: 'edit', writing: 'write', reading: 'read', fetching: 'fetch',
  'searching the web for': 'search', changing: 'change', 'a routine,': 'routine', 'making a machine,': 'machine',
};
/** A permission as [the Mac card's title, on what (the command whole, so you see what you allow), the verb]. A tool's
    bare name ("Bash", "github: create_issue") stays in the title, with nothing under it, and comes last. Null if
    unread. */
function permit(ask) {
  const body = ask?.kind === 'permission' && ask.text.match(/^Allow (.+)\?$/s)?.[1];
  if (!body) return null;
  // Agents Overview asks before it merges: "Allow merging webshop #128 Order emails → main (squash, 6 of 6 checks passed)?".
  const merge = body.match(/^merging (.+?) (#\d+ .+) \((\w+), (?:no checks|(\d+) of (\d+) checks passed)\)$/s);
  if (merge) return [S.mergeThis(merge[4] && [merge[4], merge[5]]), `${merge[2]}\n${merge[3]} · ${merge[1]}`, 'merge'];
  // What else it asks for: "Allow stopping a chat in docs in the middle of its turn: API pages · 25 min · +210 −4?".
  const rerun = body.match(/^re-running the failed checks of (.+?) (#\d+ .+)$/s);
  if (rerun) return [S.rerunThis, `${rerun[2]}\n${rerun[1]}`, 'rerun'];
  const stop = body.match(/^stopping a chat in (.+?) in the middle of its turn: (.+) · (\d+) min( · \+\d+ −\d+)?$/s)
    ?? body.match(/^stopping a chat in (.+?): (.+)$/s);
  if (stop) {
    const time = +stop[3] ? ` · ${stop[3]}${S.units.m}` : '';
    return [S.stopThis(stop[3] !== undefined), `${stop[2]}${time}${stop[4] ?? ''}\n${stop[1]}`, 'stop'];
  }
  const archive = body.match(/^archiving a workspace in (.+?): (.+) · (\d+) chats?$/s);
  if (archive) return [S.archiveThis, `${archive[2]} · ${S.nChats(+archive[3])}\n${archive[1]}`, 'archive'];
  const verb = Object.keys(VERBS).find(v => body.startsWith(v + ' '));
  if (verb) {
    const what = body.slice(verb.length + 1).replace(/^“(.*)”$/s, '$1');
    return [S.allowTo[VERBS[verb]], verb === 'changing' ? S.sentence(what) : what, VERBS[verb]];
  }
  if (body === 'starting with this plan') return [S.allowTo.plan, null, 'plan'];
  if (/^\d+ statements (?:changing \d+ rows? )?in /.test(body)) return [S.allowTo.change, S.sentence(body), 'change'];
  if (/^[\w-]+(: [\w-]+)?$/.test(body)) return [S.allowTool(body), null, 'use', body];
  return [S.allowTo.run, body, 'run'];
}
/** The word on the button that lets the agent go on. */
const allowWord = asked => ({ merge: S.merge, rerun: S.runAgain, stop: S.stop, archive: S.archive })[asked?.[2]] ?? S.allow;
/** The word on the other one: a pull request seen through to its merge stays open. */
const denyWord = ask => (ask?.later ? S.notNow : S.deny);
/** A project's tile: its icon where the Mac has one, else its first letter on its colour. */
const hueOf = name => [...name].reduce((hue, letter) => (hue * 31 + letter.charCodeAt(0)) % 360, 7);
function tileNode(name, project) {
  const tile = el('span', 'tile', name.slice(0, 1).toUpperCase());
  tile.style.setProperty('--hue', hueOf(name));
  if (/^#[0-9a-f]{6}$/i.test(project?.color?.light) && /^#[0-9a-f]{6}$/i.test(project.color.dark)) {
    tile.style.setProperty('--project-light', project.color.light);
    tile.style.setProperty('--project-dark', project.color.dark);
  }
  if (project?.icon) {
    iconOf(project.id).then(address => {
      if (!address) return;
      const image = new Image();
      image.src = address;
      image.alt = '';
      tile.classList.add('icon');
      tile.replaceChildren(image);
    });
  }
  return tile;
}
// Limit: icons are asked for again on each load, one at a time; keep them in the phone if the list gets long.
const icons = new Map();
let asking = Promise.resolve();
function iconOf(project) {
  if (!icons.has(project)) icons.set(project, asking = asking.then(() => kelp.icon(project)).catch(() => null));
  return icons.get(project);
}

const $ = id => document.getElementById(id);
const el = (tag, cls, ...children) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children.filter(Boolean));
  return node;
};
const set = (node, text) => { if (node.textContent !== text) node.textContent = text; };
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');

let mac = '';
let projects = [], kinds = [];   // every project of the Mac and what can be started there, where the Mac says
let stops = false;                // whether the Mac can stop a working agent
let manages = false;              // whether it takes a chat's menu, shows its terminal and tells of a finish
let talks = false;                // whether the Mac lets Agents Overview be talked to
let limits = [];                  // each agent's fullest plan limit, as the sidebar's foot shows them
let agents = new Map();
let paired = false;
let online = true;
let phoneOff = false;     // while not online: this phone has no network, rather than the Mac being out of reach
let panels = [];                  // the list panels of the user's extensions, the same for every project
let panel = null;         // the panel that is open: its project, its rows, and the read under way
/** Agents Overview's one chat, where it can be talked to: the line under the list leads to it, so it has no row. */
const overviewChat = () => (talks ? [...agents.values()].find(a => a.role === 'overview') : undefined);
let hasTabs = false;      // the Mac has a browser whose tabs can be shown
let tabs = null;          // the tabs' screen while it is open: its spaces, and the read under way
let open = null;          // the current visit to an agent, including its conversation and refresh state
let sending = null;
const busy = new Map();   // agent id → 'flight' (answer on its way) | 'sent' (answered, its event not here yet)
const notes = new Map();  // agent id → the line under its Allow and Deny
const came = new Map();   // agent id → what it asks, and since when that stands here (`noteAsks`)
const sheets = new Map();   // agent id → the answers so far to its dialog of several questions (`sheetOf`)
const photos = new Map();   // agent id → the pictures that go with the next message (`addPhotos`)
const apart = new Set();  // the questions several chats ask, answered one by one here (`same`)
const rowEls = new Map();

// ---- screens

function screen(name) {
  const body = document.body, was = body.dataset.screen;
  const depth = { agent: 1, panel: 1, tabs: 1, changes: 2 }, pushed = name => name in depth;
  // Back: the agent, its changes, the panel or the tabs slide out to the right as iOS pops a view, then leaves the layout.
  clearTimeout(screen.popped);
  for (const id in depth) $(id).classList.remove('leaving');
  if (depth[was] > (depth[name] ?? 0) && (name === 'list' || name === 'agent') && !reduceMotion.matches && !swiped && !wide.matches) {
    $(was).classList.add('leaving');
    screen.popped = setTimeout(() => $(was).classList.remove('leaving'), 420);
  }
  body.dataset.screen = name;
  $('list').inert = pushed(name) && !wide.matches;
  $('agent').inert = name === 'changes';
  if (swiped) {   // the swipe left both panes where it ended: they go back to their places now the agent is gone
    swiped = false;
    for (const id of ['list', ...Object.keys(depth)]) $(id).style.transform = '';
  }
}
let swiped = false;   // the agent, its changes or the panel left by a swipe back, so it has no pop to play

/** The screen before the agents. how: 'wait' only the words, 'install' the steps to the Home Screen, else a way to
    give this page a pairing link. */
function showPair(text, how = text === S.connecting ? 'wait' : 'ask') {
  paired = reaching = false;
  open?.detailRead?.abort();
  open = null;
  closePanel();
  closeTabs();
  clearTimeout(retry);
  stream?.close();
  stream = null;
  ++connection;
  for (const d of document.querySelectorAll('dialog[open]')) d.close();
  $('pair-text').textContent = text;
  $('pair-note').textContent = '';
  $('pair-steps').hidden = $('pair-copy').hidden = $('pair-here').hidden = how !== 'install';
  $('pair-paste').hidden = how !== 'ask';
  $('pair-form').hidden = true;
  screen('pair');
}
let pending = null;   // a code this page came with while it already held a pairing: used if the Mac dropped that one
kelp.on.unpaired = () => (pending ? usePair(pending) : showPair(S.scanAgain));

function usePair(code) {
  pending = null;
  forget();
  showPair(S.connecting);
  kelp.pair(decoded(code), device()).then(sync, error => {
    if (kelp.recovering()) sync();
    else showPair(error.status === 426 ? S.updateMac : error.status ? S.scanAgain : S.pairStorage);
  });
}
$('pair-copy').onclick = () => navigator.clipboard.writeText(location.href).then(
  () => { $('pair-note').textContent = S.copied; }, () => { $('pair-note').textContent = location.href; });
$('pair-here').onclick = () => usePair(codeIn(location.hash));
function given(text) {
  let url;
  try { url = new URL(text.trim(), location.href); } catch {}
  const code = url && codeIn(url.hash);
  if (!code) $('pair-note').textContent = S.badLink;
  else if (url.origin !== location.origin) $('pair-note').textContent = S.otherAddress;
  else usePair(code);
}
// The clipboard, with the system's own "Paste" asked; where it can't be read, a field to paste into by hand.
$('pair-paste').onclick = () => navigator.clipboard.readText().then(given, () => {
  $('pair-form').hidden = false;
  $('pair-link').focus();
});
$('pair-form').onsubmit = e => { e.preventDefault(); given($('pair-link').value); };

function route() {
  if (!paired) return;
  const inChanges = location.hash.startsWith('#changes='), id = decoded(location.hash.slice(inChanges ? 9 : 1));
  if (open && open.id !== id) open.detailRead?.abort();
  const at = location.hash.match(/^#panel=([^&]+)&(.+)$/)?.slice(1).map(decoded);
  if (!at || panel?.project !== at[0] || panel.id !== at[1]) closePanel();
  const inTabs = location.hash === '#tabs';
  if (!inTabs) closeTabs();
  if (at) {
    open = null;
    if (!panel) openPanel(...at);
  } else if (inTabs) {
    open = null;
    if (!tabs) openTabs();
  } else if (!id) {
    open = null;
    screen('list');
  } else if (open?.id !== id) {
    open = { id };
    $('a-reply').replaceChildren();
    $('send-error').textContent = '';
    $('text').value = localStorage.getItem('draft:' + id) ?? '';
    screen('agent');
    grow();
    $('a-body').scrollTop = 0;
    markOpenRead();
    requestOpen();
  }
  if (open && document.body.dataset.screen !== (inChanges ? 'changes' : 'agent')) {
    screen(inChanges ? 'changes' : 'agent');
    if (inChanges) openChanges();
  }
  render();
}
// A pairing link opened in a page that is already loaded only changes the hash.
addEventListener('hashchange', () => {
  const code = codeIn(location.hash);
  if (code) start(code);
  else route();
});

// ---- data

// The page names its version when the Mac serves it; the agents' list names the one the Mac has now. A page left open
// while Kelp updated loads again, once for each version, so a Mac that keeps serving another can't keep it reloading.
const servedAs = document.querySelector('meta[name="kelp-page"]')?.content;
function newerPage(page) {
  if (!servedAs || !page || page === servedAs || sessionStorage.getItem('reloaded-for') === page) return false;
  sessionStorage.setItem('reloaded-for', page);
  location.reload();
  return true;
}

function conversationChanged(before, after) {
  return before?.status !== after?.status || before?.statusAt !== after?.statusAt
    || ((after?.agent === 'codex' || after?.agent === 'omp' || after?.agent === 'pi')
      && (before?.summary !== after.summary || before?.progress !== after.progress));
}

function refresh(data, changes) {
  mac = data.mac ?? '';
  [projects, kinds, stops, talks] = [data.projects ?? [], data.kinds ?? [], data.stops === true, data.overview === true];
  manages = data.manages === true;
  limits = Array.isArray(data.limits) ? data.limits : [];
  panels = Array.isArray(data.panels) ? data.panels : [];
  hasTabs = data.tabs === true;
  if (newerPage(data.page)) return;
  const previous = open && agents.get(open.id);
  agents = new Map(data.agents.map(a => [a.id, kelp.agentFrom(a)]));
  for (const [id, { agent, revision }] of changes) {
    if (revision <= data.revision) continue;
    if (agent) agents.set(id, agent);
    else agents.delete(id);
  }
  if (open) open.gone = !agents.has(open.id);
  busy.clear();
  for (const id of sheets.keys()) if (!agents.get(id)?.ask) sheets.delete(id);
  if (!paired) {
    paired = true;
    route();
  }
  if (pushable && !needsHome) changePush().then(renderPush);
  const selected = open && agents.get(open.id);
  if (selected?.unread) markOpenRead();
  if (conversationChanged(previous, selected)) requestOpen();
  else loadOpen();   // An unchanged snapshot can still have a pending read or retry.
  render();
}

function requestOpen() {
  if (!open) return;
  open.dirty = true;
  loadOpen();
}

function markOpenRead() {
  const mine = open;
  if (document.hidden || mine.markingRead) return;
  mine.markingRead = true;
  kelp.read(mine.id).catch(() => {}).finally(() => { mine.markingRead = false; });
}

/** Puts into `mine` what an answer says changed: `skip` turns at the start that the Mac sends no more, `count` that it
    has, and the `changed` ones by their place, each whole or with other words from a place in its text on. */
function takeChanges(mine, { skip, count, changed }) {
  mine.first = (mine.first ?? 0) + skip;   // those before stay on the page, so nothing moves under a reader
  const turns = (mine.turns ?? []).slice(0, mine.first + count);
  for (const [place, turn, from] of changed) {
    const at = mine.first + place;
    turns[at] = from == null ? turn : { ...turns[at], text: turns[at].text.slice(0, from) + turn };
  }
  mine.turns = turns.length ? turns : null;
}

const detailRetryDelays = [1000, 2000, 4000];
async function loadOpen(manualRetry = false) {
  const mine = open;
  if (!mine || mine.gone || mine.detailRead || !online || document.hidden) return;
  // The Mac answers once its agent wrote more (`live`), and is asked again at once, but only while the chat is looked at.
  const waits = mine.live;
  if (waits && (document.body.dataset.screen !== 'agent' || inTerminal())) {
    if (mine.dirty) countChanges();
    mine.dirty = false;
    return;
  }
  const before = agents.get(mine.id), stood = mine.translate;
  const failure = mine.readFailure;
  if (manualRetry) {
    if (!failure?.attempt) return;
    mine.readFailure = null;
  } else if (failure) {
    const delay = detailRetryDelays[failure.attempt - 1];
    if (delay == null || performance.now() - mine.lastRead < delay) return;
  } else if (!waits && (!mine.dirty || (mine.lastRead != null && performance.now() - mine.lastRead < 1000))) return;
  mine.detailRead = new AbortController();
  mine.dirty = false;
  let draw = render;
  if (failure) $('a-retry').disabled = true;
  try {
    const { lastReply, turns, skip, count, changed, conversation, same, unreadable, translate, live, ...agent } =
      await kelp.get(mine.id, mine.detailRead.signal, mine.conversation);
    if (open !== mine || mine.gone) return;
    // A summary event can arrive while the Mac is still reading the transcript.
    if (!agent.id) draw = renderAgent;   // what only changed comes without the agent
    else if (agents.get(mine.id) === before) agents.set(mine.id, kelp.agentFrom(agent));
    if (changed) takeChanges(mine, { skip, count, changed });
    else if (!same) {
      mine.reply = lastReply ?? null;
      mine.turns = Array.isArray(turns) && turns.length ? turns : null;
      mine.first = 0;
      mine.unreadable = !mine.turns && mine.reply == null && unreadable === true;
    }
    if (!same) mine.content = conversation ?? (mine.turns ? JSON.stringify(mine.turns) : mine.unreadable ? S.unreadable : mine.reply);
    mine.conversation = conversation;
    if (!mine.turning && mine.translate === stood) mine.translate = translate;   // else the switch was turned since
    mine.live = live === true;
    mine.dirty ||= !!translate?.left && !translate.off;   // the Mac has more of it translated by the next read
    mine.readFailure = null;
  } catch (e) {
    if (open !== mine || mine.gone || mine.detailRead.signal.aborted) return;
    if (e.status === 404 || e.status === 410) {
      mine.readFailure = null;
      if (agents.get(mine.id) === before) {
        mine.gone = true;
        agents.delete(mine.id);
      } else mine.dirty = true;   // A newer snapshot still listed this agent. Check it again.
    } else if (waits) {   // The way broke off while it waited. Read it anew, and only if that fails too say so.
      mine.live = false;
      mine.dirty = true;
    } else if ([0, 408, 429].includes(e.status)) {   // api.js reports network and server errors as status 0
      const attempt = (mine.readFailure?.attempt ?? 0) + 1;
      mine.readFailure = { attempt, message: attempt <= detailRetryDelays.length ? S.readRetrying : S.readFailed };
    } else {
      mine.readFailure = { message: S.readFailed };
    }
  } finally {
    mine.lastRead = performance.now();
    mine.detailRead = null;
  }
  if (!document.hidden) draw();
  countChanges();
  readScreen();
  if (mine.live) loadOpen();
}
/** The open chat isn't looked at any more, so the Mac needn't answer once more of it is written. */
const lookAway = () => { if (open?.live) open.detailRead?.abort(); };

function upsert(raw) {
  const a = kelp.agentFrom(raw), old = agents.get(a.id);
  agents.set(a.id, a);
  if (busy.get(a.id) === 'sent') busy.delete(a.id);
  if (!a.ask) { notes.delete(a.id); sheets.delete(a.id); }
  if (open?.id === a.id) {
    open.gone = false;
    if (conversationChanged(old, a)) requestOpen();
    if (a.unread) markOpenRead();
  }
  render();
}

// The stream, and the list again each time it opens: the server doesn't resend what happened while it was down.
let stream, retry, delay = 1000, connection = 0;

async function sync() {
  clearTimeout(retry);
  stream?.close();
  stream = null;
  const generation = ++connection;
  if (kelp.recovering()) {
    try { await kelp.recoverPair(); }
    catch (error) { if (generation === connection) lost(error); return; }
    if (generation !== connection) return;
  }
  const mine = stream = kelp.events();
  let changes = new Map(), through = -1;
  mine.onopen = async signal => {
    try {
      const data = await kelp.list(signal);
      if (stream !== mine) return;
      through = data.revision ?? -1;
      refresh(data, changes);
      changes = null;
      delay = 1000;
      setOnline(true);
      readPanel();
      readTabs();
    } catch (error) { if (stream === mine) lost(error); }
  };
  mine.onerror = error => { if (stream === mine) lost(error); };
  mine.addEventListener('agent', e => {
    if (mine !== stream || e.revision <= through) return;
    const raw = JSON.parse(e.data);
    if (changes) changes.set(raw.id, { agent: kelp.agentFrom(raw), revision: e.revision });
    else upsert(raw);
  });
  mine.addEventListener('removed', e => {
    if (mine !== stream || e.revision <= through) return;
    const { id } = JSON.parse(e.data);
    if (changes) { changes.set(id, { agent: null, revision: e.revision }); return; }
    agents.delete(id);
    if (open?.id === id) open.gone = true;
    render();
  });
}

function lost(error) {
  stream?.close();
  stream = null;
  if (error?.status === 401) return kelp.on.unpaired();
  // Launched while the Mac sleeps: nothing to list yet, so say so (and keep a way to pair again) while it retries.
  if (error && !paired && !reaching) { showPair(S.cantReach(mac)); reaching = true; }
  if (error) {
    setOnline(false);
    whoIsOff(error);
  }
  clearTimeout(retry);
  retry = setTimeout(sync, delay);
  delay = Math.min(delay * 2, 30000);
}

/** Says which side is off: this phone, when it has no network or the page's own address doesn't answer, else the Mac. */
async function whoIsOff(error) {
  let phone = !navigator.onLine;
  // Limit: where the Mac serves the page itself (Tailscale, an address of yours) the page's address is the Mac's, so a
  // phone whose network goes nowhere reads as the Mac being asleep.
  if (!phone && !error.reached && !servedAs) {
    phone = await fetch('/api/call', { method: 'HEAD', cache: 'no-store' }).then(() => false, () => true);
  }
  if (online || phoneOff === phone) return;
  phoneOff = phone;
  render();
}

function setOnline(value) {
  if (value) phoneOff = false;
  if (online === value) return;
  online = value;
  render();
}

// iOS stops the page in the background: start over when it's seen again, or when the network is back.
let reaching = false;   // paired, but the Mac hasn't answered since launch
const again = () => { if (paired || reaching) { delay = 1000; sync(); } };
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') again();
  else lookAway();
});
addEventListener('online', again);
// The network went: say so at once; a stream on a dead Wi-Fi can stay silent until TCP gives up.
addEventListener('offline', () => { if (paired || reaching) lost(new TypeError('offline')); });

// ---- answers

/** A question that came just now, or whose words did (a translation moves its answers), takes neither a tap nor words,
    which were on their way to what stood there before. */
function noteAsks() {
  for (const { id, ask } of agents.values()) {
    const says = (_, value) => typeof value === 'string' && id === open?.id ? told(value) : value;
    const what = ask ? JSON.stringify(ask, says) : null, was = came.get(id);
    if (was?.what !== what) came.set(id, { what, at: was ? performance.now() : -Infinity });
  }
}
const cameJustNow = id => performance.now() - came.get(id)?.at <= 600;

const choose = (agent, answer) => answering(agent, ({ id, ask }) => kelp.choose(id, answer, ask.text, ask.id, ask.whole));
/** Sends an answer to what the agent asks; the buttons rest until the agent's next event. */
async function answering(agent, send) {
  const { id, ask } = agent, question = ask?.text;
  if (question == null || busy.has(id) || !online || cameJustNow(id)) return;
  busy.set(id, 'flight');
  notes.delete(id);
  render();
  try {
    const result = await send(agent);
    if (result?.ok === false) {
      busy.delete(id);
      notes.set(id, S.changed);
      if (open?.id === id) requestOpen();
      else {
        const before = agents.get(id);
        const data = await kelp.list().catch(() => null);
        const row = data?.agents.find(a => a.id === id);
        if (row && agents.get(id) === before) upsert(row);
      }
    } else if (agents.get(id)?.ask?.text === question && agents.get(id)?.ask?.id === ask.id) {
      // The page doesn't change the status itself: the buttons stay off until the agent's event says what happened.
      busy.set(id, 'sent');
      setTimeout(() => { if (busy.get(id) === 'sent') { busy.delete(id); render(); } }, 10000);
    } else {
      busy.delete(id);
    }
  } catch (e) {
    busy.delete(id);
    if (e.status !== 401) notes.set(id, e.message || S.failed(mac));
  }
  render();
}

/** Sends once and never again by itself: a second try could type the text twice. From the field, the pictures over it
    go first; one that reached the Mac isn't sent again by the next try. */
async function send(text, fromField) {
  const id = open?.id, pictures = fromField ? photos.get(id) ?? [] : [];
  if (!id || !(text.trim() || pictures.length) || sending) return;
  // Words that answer it, or wait for its turn to end, come elsewhere than at the chat's end.
  // Limit: a few go in while it works (a slash command, once it has answered and only its work runs on).
  const goesIn = !['waiting', 'working'].includes(agents.get(id)?.status);
  const asked = agents.get(id)?.ask?.id ?? '';   // before the pictures go up
  sending = { id, clearDraft: fromField };
  $('send-error').textContent = '';
  renderAgent();
  try {
    for (const picture of pictures) picture.name ??= await kelp.photo(id, await jpeg(picture.file));
    const names = pictures.map(picture => picture.name).join(' ').trim();
    // The pictures first, as the Mac's chat sends them, but after a slash command.
    const message = !names ? text : text.startsWith('/') ? `${text} ${names}` : `${names} ${text}`.trim();
    if (message.trim()) await kelp.reply(id, message, asked);
    sentAt = performance.now();
    if (goesIn) toEnd(id);
    for (const picture of pictures) URL.revokeObjectURL(picture.address);
    photos.delete(id);
    if (sending.clearDraft) {
      localStorage.removeItem('draft:' + id);
      if (open?.id === id) { $('text').value = ''; grow(); }
    }
  } catch (e) {
    if (open?.id === id && e.status !== 401) $('send-error').textContent = e.message || S.failed(mac);
  }
  sending = null;
  renderAgent();
}

/** The page goes to the chat's end, where what you sent comes. */
function toEnd(id) {
  if (open?.id === id && open.turns) $('a-body').scrollTop = $('a-body').scrollHeight;
}

/** A picture as a JPEG of at most 2048 pixels a side: a few calls to send, and still sharp enough to read. */
async function jpeg(file) {
  const image = await createImageBitmap(file), scale = Math.min(1, 2048 / Math.max(image.width, image.height));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(image.width * scale);
  canvas.height = Math.round(image.height * scale);
  const paint = canvas.getContext('2d');
  paint.fillStyle = '#fff';   // what a transparent picture shows through
  paint.fillRect(0, 0, canvas.width, canvas.height);
  paint.drawImage(image, 0, 0, canvas.width, canvas.height);
  const blob = await new Promise(done => canvas.toBlob(done, 'image/jpeg', 0.85));
  return new Uint8Array(await blob.arrayBuffer());
}

/** Keeps the picked pictures over the field; they go with your words.
    Limit: held by the page alone, so they are gone if iOS closes the app before you send. */
function addPhotos(files) {
  if (!open || !files.length) return;
  photos.set(open.id, [...(photos.get(open.id) ?? []), ...files.map(file => ({ file, address: URL.createObjectURL(file) }))]);
  renderAgent();
  text.focus();
}
function removePhoto(id, picture) {
  URL.revokeObjectURL(picture.address);
  const left = photos.get(id).filter(one => one !== picture);
  if (left.length) photos.set(id, left); else photos.delete(id);
  renderAgent();
}

/** Puts a message taken back into the field, before what is typed there. */
function putBack(id, words) {
  const draft = [words, localStorage.getItem('draft:' + id)].filter(Boolean).join('\n');
  localStorage.setItem('draft:' + id, draft);
  if (open?.id === id) { text.value = draft; grow(); }
}
/** A held message sent at once, or taken back. */
const moving = new Set();
async function moveHeld(id, words, now) {
  if (moving.has(id) || !online) return;
  moving.add(id);
  $('send-error').textContent = '';
  renderAgent();
  try {
    const { ok } = await kelp.next(id, words, now);
    if (ok) (now ? toEnd : putBack)(id, words);
  } catch (e) {
    if (open?.id === id && e.status !== 401) $('send-error').textContent = e.message || S.failed(mac);
  }
  moving.delete(id);
  renderAgent();
}

let stopping = false, sentAt = -Infinity;
async function stop() {
  const id = open?.id;
  if (!id || stopping) return;
  stopping = true;
  renderAgent();
  try {
    const back = await kelp.stop(id);
    if (back?.text) putBack(id, back.text);
  } catch (e) {
    if (open?.id === id && e.status !== 401) $('send-error').textContent = e.message || S.failed(mac);
  }
  stopping = false;
  renderAgent();
}

// ---- drawing

/** Finished, and you haven't looked; a paused one marked unread waits for a look too, as on the Mac. */
const isNews = a => a.unread && (a.status === 'done' || a.status === 'hibernated');
const rank = a =>
  a.status === 'waiting' ? 0
  : a.status === 'error' || a.limit ? 1
  : isNews(a) ? 2
  : a.status === 'working' ? 3 : 4;

function ago(at) {
  const s = (Date.now() - Date.parse(at)) / 1000;
  if (!(s >= 60)) return Number.isNaN(s) ? '' : S.now;
  return s < 3600 ? `${s / 60 | 0}${S.units.m}` : s < 86400 ? `${s / 3600 | 0}${S.units.h}` : `${s / 86400 | 0}${S.units.d}`;
}


function answerButton(agent, answer, label, cls = '') {
  const button = el('button', cls, label);
  button.type = 'button';
  button.disabled = busy.has(agent.id) || !online;
  button.onclick = () => choose(agent, answer);
  return button;
}

/** While its request to the model fails and is sent again: why, and how many times. */
const failingOf = a => a.failing && S.failing(a.failing.why, a.failing.times);
/** The line under a chat's name, where the sidebar has one: what it asks, why it stopped; and, as the phone has no
    hover card, why its requests fail or its plan while it works. Any other chat is its name alone. */
function lineOf(a) {
  const asked = permit(a.ask), plan = planOf(a);
  const what = asked ? asked[0]
    : a.ask ? S.sentence(a.ask.text)
    : a.limit ? `${S.limitLead} ${S.limitShort(a.limit.kind, a.limit.resets)}`
    : a.status === 'error' ? a.summary
    : failingOf(a) ?? (plan ? planLine(plan) : null);
  return what ? el('p', 'line' + (a.ask ? ' question' : ''), el('span', 'says', what)) : null;
}
/** Whether a chat's row says how long ago: only while it waits on you or has stopped, as in the sidebar. */
const timed = a => !!a.ask || a.status === 'waiting' || a.status === 'error' || !!a.limit;

function row(a) {
  let li = rowEls.get(a.id);
  if (!li) rowEls.set(a.id, li = el('li', 'row'));
  const time = timed(a) ? ago(a.statusAt) : '', note = notes.get(a.id);
  const sig = JSON.stringify([a, time, note, busy.has(a.id), online]);
  if (li.sig === sig) return li;
  li.sig = sig;

  const ink = inkOf(a), asked = permit(a.ask), name = a.title || a.agentName || '';
  const needs = a.status === 'waiting';
  const link = el('a', 'open',
    logoNode(a.agent, a.agentName, ink, planOf(a)),
    el('span', 'name', name),
    el('span', 'time', time),
    needs && a.project && el('span', 'from', a.project),
    lineOf(a));
  link.href = '#' + encodeURIComponent(a.id);
  link.setAttribute('aria-label', [name, a.limit ? S.limitWord(a.limit.kind) : S.status[a.status], a.project,
    a.unread && S.unread].filter(Boolean).join(', '));
  li.dataset.status = a.status;
  li.dataset.ink = ink;
  li.replaceChildren(link);
  // A permission is answered in place: what it would run, then Deny, This Session where the agent offers it, Allow.
  if (a.ask?.kind === 'permission') {
    li.append(el('div', 'inline',
      asked?.[1] && el('code', 'command', asked[1]),
      el('div', 'answer', answerButton(a, 'deny', denyWord(a.ask)),
        a.ask.session && answerButton(a, 'session', S.session, 'session'), answerButton(a, 'allow', allowWord(asked), 'primary')),
      a.ask.session && el('p', 'hint', S.sessionHint(a.ask.session)),
      note && el('p', 'note', note)));
  } else {
    if (needs) {
      const answer = el('button', '', S.answer);
      answer.type = 'button';
      answer.onclick = () => link.click();
      li.append(el('div', 'answer', answer));
    }
    if (note) li.append(el('p', 'note', note));
  }
  return li;
}

/** What makes two chats' permissions the same question, as Kelp's card groups them: the words, case and spacing aside. */
const sameWords = a => (a.ask?.kind === 'permission' && permit(a.ask) ? a.ask.text.toLowerCase().replace(/\s+/g, ' ').trim() : null);

/** One card for two chats or more of a project that ask the same: the command, the chats, then One by One (their own
    rows again), Deny All and Allow All, each chat answered its own question. */
function sameCard(key, its) {
  let li = sameEls.get(key);
  if (!li) sameEls.set(key, li = el('li', 'same'));
  const off = !online || its.some(a => busy.has(a.id)), note = its.map(a => notes.get(a.id)).find(Boolean);
  const sig = JSON.stringify([its, off, note]);
  if (li.sig === sig) return li;
  li.sig = sig;
  const asked = permit(its[0].ask);
  const all = (answer, label, cls = '') => {
    const button = el('button', cls, label);
    button.type = 'button';
    button.disabled = off;
    button.onclick = () => Promise.all(its.map(a => choose(a, answer)));
    return button;
  };
  const apartButton = el('button', '', S.oneByOne);
  apartButton.type = 'button';
  apartButton.disabled = off;
  apartButton.onclick = () => { apart.add(key); renderList(); };
  li.replaceChildren(...[
    el('p', 'lead', S.same(its.length, [S.verbs[asked[2]], asked[3]].filter(Boolean).join(' '))),
    its[0].project && el('p', 'from', its[0].project),
    asked[1] && el('code', 'command', asked[1]),
    el('ul', '', ...its.map(a => {
      const link = el('a', '', logoNode(a.agent, a.agentName), el('span', '', a.title || a.agentName || ''));
      link.href = '#' + encodeURIComponent(a.id);
      return el('li', '', link);
    })),
    el('div', 'answer', apartButton, all('deny', S.denyAll), all('allow', S.allowAll, 'primary')),
    note && el('p', 'note', note)].filter(Boolean));
  return li;
}
const sameEls = new Map();   // question → its card

function renderList() {
  for (const [id, li] of rowEls) li.classList.toggle('current', open?.id === id);   // the one beside the list
  set($('mac'), mac || 'Kelp');
  $('offline').hidden = online;
  set($('offline-text'), phoneOff ? S.phoneOffline : S.cantReach(mac));
  $('list').classList.toggle('stale', !online);
  // At the top only what wants you, as the sidebar's top: how many need you, and how many work. Done is no count.
  const all = [...agents.values()];
  const counts = [['waiting', 'asks'], ['working', 'ring']]
    .map(([kind, icon]) => [kind, icon, all.filter(a => a.status === kind).length]).filter(([, , n]) => n);
  const sig = JSON.stringify(counts);
  if ($('counts').sig !== sig) {
    $('counts').sig = sig;
    $('counts').replaceChildren(...counts.map(([kind, icon, n]) => {
      // The working ones are a ring and a number, as on the Mac; the words stay for VoiceOver.
      const one = el('span', '', iconNode(icon), kind === 'waiting' ? `${n} ${S.counts[kind](n)}` : String(n));
      if (kind !== 'waiting') one.setAttribute('aria-label', `${n} ${S.counts[kind](n)}`);
      one.dataset.kind = kind;
      return one;
    }));
  }
  $('counts').hidden = !counts.length;
  const overview = overviewChat(), listed = all.filter(a => a !== overview);
  $('empty').hidden = listed.length > 0;
  set($('empty'), S.empty(mac));
  renderAsk(overview);
  renderAway(listed);
  renderLimits();

  for (const [id, li] of rowEls) if (!agents.has(id)) { li.remove(); rowEls.delete(id); }
  const needs = listed.filter(a => a.status === 'waiting').sort((a, b) => Date.parse(a.statusAt) - Date.parse(b.statusAt));
  renderNeeds(needs);
  // Each project with its other chats, what failed or finished first; then the chats of no project. A project whose
  // chats all need you stays for its panels.
  const rest = listed.filter(a => a.status !== 'waiting')
    .sort((a, b) => rank(a) - rank(b) || Date.parse(b.statusAt) - Date.parse(a.statusAt));
  const known = new Map(projects.map(p => [p.id, p])), byProject = new Map();
  for (const a of [...rest, ...needs]) {
    const key = projectKey(a);
    if (!byProject.has(key)) byProject.set(key, { key, name: a.project ?? '', project: known.get(a.projectId), its: [] });
    if (a.status !== 'waiting') byProject.get(key).its.push(a);
  }
  const chats = byProject.get('chats');
  byProject.delete('chats');
  const shown = [...byProject.values(), ...(chats ? [chats] : [])].filter(one => one.its.length || (one.project && panels.length));
  for (const [key, group] of groupEls) if (!shown.some(one => one.key === key)) { group.li.remove(); groupEls.delete(key); }
  place($('rows'), shown.map(one => {
    const group = groupOf(one);
    // The quiet ones (paused, ended, idle, done and seen) fold into one line once there are two of them.
    const quiet = one.its.filter(a => rank(a) === 4);
    const folded = quiet.length > 1 && !unfolded.has(one.key);
    const rows = (folded ? one.its.filter(a => !quiet.includes(a)) : one.its).map(row);
    if (quiet.length > 1) {
      const tally = {};
      for (const a of quiet) tally[S.quiet[a.status] ?? S.quiet.idle] = (tally[S.quiet[a.status] ?? S.quiet.idle] ?? 0) + 1;
      const parts = Object.entries(tally).map(([word, n]) => `${n} ${word}`).join(', ');
      set(group.fold.firstChild.lastChild, folded ? S.more(quiet.length, parts) : S.fewer);
      group.fold.firstChild.setAttribute('aria-expanded', String(!folded));
      rows.push(group.fold);
    }
    if (one.project) rows.push(...panelLinks(group, one.project));
    place(group.ul, rows);
    return group.li;
  }));
  $('new-chat').hidden = !(kinds.length && projects.length);
  $('new-chat').disabled = !online;
}
/** Puts `nodes` in `parent` in place of what it has, unless they are there already; the focus stays where it was. */
function place(parent, nodes) {
  if (nodes.length === parent.children.length && nodes.every((node, i) => node === parent.children[i])) return;
  const focused = document.activeElement;
  parent.replaceChildren(...nodes);
  if (parent.contains(focused) && document.activeElement !== focused) focused.focus({ preventScroll: true });
}
const projectKey = a => a.projectId ?? (a.project ? 'named:' + a.project : 'chats');

/** The chats that need you, together at the top. Two of a project or more that ask the same share one card, where the
    first of them would be. */
function renderNeeds(needs) {
  const asking = new Map(), cards = new Set(), nodes = [];
  const keyOf = a => { const words = sameWords(a); return words && projectKey(a) + '\n' + words; };
  for (const key of apart) if (!needs.some(a => keyOf(a) === key)) apart.delete(key);
  for (const a of needs) { const key = keyOf(a); if (key && !apart.has(key)) asking.set(key, [...(asking.get(key) ?? []), a]); }
  for (const a of needs) {
    const key = keyOf(a), its = asking.get(key) ?? [];
    if (its.length < 2) nodes.push(row(a));
    else if (!cards.has(key)) { cards.add(key); nodes.push(sameCard(key, its)); }
  }
  for (const [key, li] of sameEls) if (!cards.has(key)) { li.remove(); sameEls.delete(key); }
  const box = $('needs');
  if (!needsWere.every((node, i) => node === nodes[i])) needsMoved = performance.now();
  needsWere = nodes;
  place(box, nodes);
  box.hidden = !nodes.length;
}
// A card that is answered goes, and the next one takes its place: the second tap of a double tap, or a tap on its way
// just then, would answer another chat's question.
let needsWere = [], needsMoved = -Infinity;
$('needs').addEventListener('click', e => {
  if (performance.now() - needsMoved > 600) return;
  e.preventDefault();
  e.stopPropagation();
}, true);

/** The time you were last away for 30 minutes or more: its start, its end and how long, until closed or the next one.
    Limit: a chat's times are the Mac's clock and these the phone's, so clocks apart shift what counts as finished then. */
let away = null;
function noteSeen() {
  if (!paired || !online || document.hidden) return;   // a list the Mac didn't answer for hasn't been seen
  const now = Date.now(), last = Number(localStorage.getItem('seen-at'));
  if (last && now - last >= 30 * 60000) away = { from: last, to: now, time: ago(new Date(last).toISOString()) };
  localStorage.setItem('seen-at', now);
}
/** What finished in that time, newest first, each with its recap or last words. It goes once you have opened them all. */
const AWAY_ROWS = 4;
function renderAway(chats) {
  noteSeen();
  const finished = away && talks ? chats.filter(a => a.status === 'done' && Date.parse(a.statusAt) > away.from && Date.parse(a.statusAt) <= away.to)
    .sort((a, b) => Date.parse(b.statusAt) - Date.parse(a.statusAt)) : [];
  $('away').hidden = !finished.some(a => a.unread);
  const sig = JSON.stringify([away, finished]);
  if ($('away').hidden || $('away').sig === sig) return;
  $('away').sig = sig;
  set($('away-title'), S.away(away.time));
  $('away-close').setAttribute('aria-label', S.close);
  $('away-rows').replaceChildren(...finished.slice(0, AWAY_ROWS).map(a => {
    const link = el('a', '', logoNode(a.agent, a.agentName, inkOf(a)), el('span', 'name', a.title || a.agentName || ''),
      el('span', 'says', a.summary || S.status.done));
    link.href = '#' + encodeURIComponent(a.id);
    link.dataset.ink = inkOf(a);
    return link;
  }));
  $('away-more').hidden = finished.length <= AWAY_ROWS;
  set($('away-more'), S.planMore(finished.length - AWAY_ROWS));
}
$('away-close').onclick = () => { away = null; renderList(); };

/** The line to Agents Overview: what you type there starts its chat. While it has one, the line is the way into it. */
let startingOverview = false;
function renderAsk(chat) {
  const asks = chat?.status === 'waiting', field = $('ask-text');
  $('ask').hidden = !talks;
  $('ask').classList.toggle('asks', asks);
  field.readOnly = !!chat || startingOverview;
  field.placeholder = asks ? S.overviewAsks : S.askOrStart;
  field.setAttribute('aria-label', field.placeholder);
  $('ask-send').disabled = !online || startingOverview;
}
/** Opens Overview's chat with its prompt ready, in the tap itself: iOS brings the keyboard up only then. What was typed
    here meanwhile goes along. */
function goToOverview(chat) {
  const typed = $('ask-text').value;
  if (typed) localStorage.setItem('draft:' + chat.id, typed);
  $('ask-text').value = $('ask-error').textContent = '';
  location.hash = encodeURIComponent(chat.id);
  route();
  if (chat.status !== 'waiting') text.focus();
}
$('ask').onclick = () => { const chat = overviewChat(); if (chat) goToOverview(chat); };
$('ask').onsubmit = async e => {
  e.preventDefault();
  const typed = $('ask-text').value.trim(), chat = overviewChat();
  if (chat) return goToOverview(chat);
  if (!typed || startingOverview || !online) return;
  startingOverview = true;
  $('ask-error').textContent = '';
  renderAsk();
  try {
    const { id } = await kelp.overview(typed);
    $('ask-text').value = '';
    location.hash = encodeURIComponent(id);
  } catch (error) {
    $('ask-error').textContent = error.message || S.failed(mac);   // the words stay in the line
  }
  startingOverview = false;
  renderAsk(overviewChat());
};

/** The plans' limits at the foot, each agent's logo, share and meter on one line, in the text's shades at 70% and 90%.
    A tap opens them as Kelp's sidebar shows them, a line an agent with its name and window. */
let limitsOpen = false;
$('limits').onclick = () => { limitsOpen = !limitsOpen; renderLimits(); };
function renderLimits() {
  const foot = $('limits'), sig = JSON.stringify(limits);
  foot.hidden = !limits.length;
  $('tail').classList.toggle('spread', limitsOpen);
  foot.setAttribute('aria-expanded', String(limitsOpen));
  if (foot.sig === sig) return;
  foot.sig = sig;
  foot.replaceChildren(...limits.map(({ agent, name, share, window }) => {
    const meter = el('span');
    meter.style.width = `${Math.max(0, Math.min(100, share))}%`;
    return el('span', 'limit' + (share >= 90 ? ' full' : share >= 70 ? ' high' : ''),
      logoNode(agent, name), el('span', 'named', name), S.windows[window] && el('span', 'window', S.windows[window]),
      el('span', 'meter', meter), el('span', 'share', `${share}%`));
  }));
}

const groupEls = new Map();   // project → {li, ul, fold}
const unfolded = new Set();   // projects whose quiet agents are shown
/** The line a project's quiet chats fold into, a tap on which opens and closes it. */
function foldLine(flip) {
  const toggle = el('button', 'fold', iconNode('back'), el('span'));
  toggle.type = 'button';
  toggle.onclick = () => { flip(); renderList(); };
  return el('li', 'more', toggle);
}
function groupOf({ key, name, project }) {
  let group = groupEls.get(key);
  const appearance = JSON.stringify([name, project?.icon, project?.color]);
  if (group?.appearance !== appearance) {
    const ul = el('ul');
    const head = key === 'chats'
      ? el('h2', 'project', iconNode('chats'), el('span', 'label', S.chats))
      : el('h2', 'project', tileNode(name, project), el('span', 'label', name));
    groupEls.set(key, group = { appearance, ul, fold: foldLine(() => { unfolded.has(key) ? unfolded.delete(key) : unfolded.add(key); }), li: el('li', 'group', head, ul) });
  }
  return group;
}

/** The Panels heading under a project's chats, and a row for each panel. None without panels. */
function panelLinks(group, project) {
  const sig = JSON.stringify(panels);
  if (group.panelsAs !== sig) {
    group.panelsAs = sig;
    group.panels = panels.map(({ id, title }) => {
      const link = el('a', '', el('span', 'label', title), iconNode('back')), li = el('li', 'to-panel', link);
      link.href = `#panel=${encodeURIComponent(project.id)}&${encodeURIComponent(id)}`;
      li.panel = id;
      return li;
    });
    if (panels.length) group.panels.unshift(el('li', 'panels-head', S.panels));
  }
  for (const li of group.panels) li.classList.toggle('current', panel?.project === project.id && panel.id === li.panel);
  return group.panels;
}

// ---- a chat's terminal

/** Whether the open chat shows its terminal: Kelp can't read its conversation, or it was asked for in ⋯. */
const inTerminal = () => manages && !!open && !open.gone && !!(open.terminal || open.unreadable);

/** Reads what the terminal shows, every two seconds while it is looked at, and soon after a key. */
async function readScreen(soon = false) {
  const mine = open;
  if (!inTerminal() || mine.screenRead || !online || document.hidden || document.body.dataset.screen !== 'agent') return;
  if (!soon && performance.now() - mine.screenAt < 1900) return;
  mine.screenRead = true;
  let words;
  try {
    const { text, seen, same } = await kelp.screen(mine.id, mine.screenSeen);
    if (!same) [words, mine.screenSeen] = [kelp.screenText(text), seen];
  } catch (error) { if (!mine.screenSeen) words = error.message || S.screenFailed; }
  mine.screenRead = false;
  mine.screenAt = performance.now();
  if (open !== mine || words == null) return;
  const body = $('a-body'), follow = !mine.screenShown || nearEnd(body);
  mine.screenShown = true;
  set($('a-screen'), words);
  if (follow) body.scrollTop = body.scrollHeight;
}
/** Shows the terminal in place of the conversation, or the conversation again. */
function showTerminal(on) {
  if (on) lookAway();
  open.terminal = on;
  render();
  $('a-body').scrollTop = $('a-body').scrollHeight;
  readScreen(true);
}
$('keys').append(...Object.entries({ esc: 'esc', tab: 'tab', up: '↑', down: '↓', enter: '⏎' }).map(([key, label]) => {
  const button = el('button', '', label);
  button.type = 'button';
  if (S.keyNames[key]) button.setAttribute('aria-label', S.keyNames[key]);
  // The field keeps the keyboard up while a key is tapped.
  button.onpointerdown = e => e.preventDefault();
  button.onclick = async () => {
    const mine = open;
    $('send-error').textContent = '';
    try { await kelp.key(mine.id, key); } catch (error) {
      if (open === mine) $('send-error').textContent = error.message || S.failed(mac);
      return;
    }
    setTimeout(() => readScreen(true), 200);   // the program draws first
  };
  return button;
}));

// ---- a chat's menu

$('a-more').onclick = () => {
  const a = agents.get(open.id);
  set($('chat-title'), a.title || a.agentName);
  set($('chat-terminal'), open.terminal ? S.showTalk : S.showTerminal);
  $('chat-terminal').hidden = !!open.unreadable;   // it shows already
  for (const id of ['chat-rename', 'chat-unread', 'chat-close']) $(id).disabled = !online;
  open.turnFailed = null;
  requestOpen();   // the switch may have been turned on the Mac
  $('chat-menu').showModal();
};
/** The switch that shows what the agent says in the reader's language, where the Mac has one. */
function renderTranslate() {
  const { to, on, off } = open.translate ?? {};
  $('chat-translate').hidden = !to;
  if (!to) return;
  set($('translate-title'), S.translateTo(new Intl.DisplayNames([document.documentElement.lang], { type: 'language' }).of(to)));
  set($('translate-state'), open.turnFailed ?? (off === 'closed' ? S.openKelp : S.notTranslated[off] ?? S.onYourMac));
  $('translate-toggle').checked = on;
  $('translate-toggle').disabled = !online || off === 'closed';
}
$('translate-toggle').onchange = async () => {
  const mine = open;
  let on = $('translate-toggle').checked;
  Object.assign(mine, { turning: true, turnFailed: null, translate: { ...mine.translate, on } });
  try { await kelp.translate(mine.id, on); }
  catch (error) { [on, mine.turnFailed] = [!on, error.message || S.failed(mac)]; }
  Object.assign(mine, { turning: false, translate: { ...mine.translate, on } });
  if (open !== mine) return;
  render();
  requestOpen();
};
$('chat-terminal').onclick = () => { $('chat-menu').close(); showTerminal(!open.terminal); };
$('chat-unread').onclick = async () => {
  const mine = open;
  $('chat-menu').close();
  // Back to the list first: a chat on screen is marked read.
  location.hash = '';
  await kelp.unread(mine.id).catch(() => {});
};
$('chat-rename').onclick = () => {
  $('chat-menu').close();
  $('rename-error').textContent = '';
  $('rename-text').value = agents.get(open.id)?.title ?? '';
  $('rename').showModal();
  $('rename-text').select();
};
$('rename-no').onclick = () => $('rename').close();
$('rename-form').onsubmit = async e => {
  e.preventDefault();
  $('rename-yes').disabled = true;
  try {
    await kelp.rename(open.id, $('rename-text').value.trim());
    $('rename').close();
  } catch (error) { $('rename-error').textContent = error.message || S.failed(mac); }
  $('rename-yes').disabled = false;
};
$('chat-close').onclick = () => {
  const mine = open, a = agents.get(mine.id);
  $('chat-menu').close();
  askFirst(S.closeAsk(a.title || a.agentName, a.status === 'working'), S.closeYes, async () => {
    await kelp.close(mine.id);
    if (open === mine) location.hash = '';
  });
};

// ---- what the agent changed

/** Lines added and removed, in green and red; nothing where they aren't known. */
function countsIn(box, added, removed) {
  set(box.querySelector('.add'), added == null ? '' : `+${added}`);
  set(box.querySelector('.del'), removed == null ? '' : `−${removed}`);
}

/** Reads how much the open agent changed: when its chat is opened, when its state changes, and every ten seconds at most
    while it works. While its changes are on screen it reads them whole. The newest read wins. */
async function countChanges(whole = document.body.dataset.screen === 'changes', again = false) {
  const mine = open, status = agents.get(mine?.id)?.status;
  if (!mine || mine.gone || !online || document.hidden || !status || mine.old) return;
  if (!again && mine.countedAs === status && performance.now() - mine.countedAt < 10000) return;
  const read = mine.counting = {};
  Object.assign(mine, { countedAs: status, countedAt: performance.now() });
  try {
    const changes = await kelp.changes(mine.id, !whole);
    if (mine.counting !== read) return;
    mine.changes = { files: mine.changes?.files, ...changes };
    mine.changesError = '';
  } catch (error) {
    if (mine.counting !== read) return;
    mine.old = error.status === 404;   // an older Kelp on the Mac doesn't say, and isn't asked again
    // Only the files' own screen says it: a folder without git has nothing to count.
    mine.changesError = error.message || (error.status ? S.changesFailed : S.failed(mac));
  }
  if (open === mine) render();
}

function openChanges() {
  lookAway();
  $('c-body').scrollTop = 0;
  countChanges(true, true);
  readPull();
}

/** The branch's pull request, read each time the changes are opened, after a merge too. */
async function readPull() {
  const mine = open;
  try { mine.pull = await kelp.pull(mine.id); } catch { return; }   // decoration: the changes show without it
  if (open === mine) render();
}

function fileNode({ path, added, removed, hunks, binary }) {
  const at = path.lastIndexOf('/') + 1;
  const head = el('h2', 'file', el('span', 'path', at && el('span', 'folder', path.slice(0, at)), el('b', '', path.slice(at))),
    el('span', 'add'), el('span', 'del'));
  if (hunks) countsIn(head, added, removed);
  else return el('section', '', head, el('div', 'lines', el('div', 'in', binary ? S.binary : S.large)));
  const lines = el('div', 'lines');
  hunks.forEach(({ name, lines: all }, i) => {
    if (name || i) lines.append(el('div', 'in', name || '…'));
    // A line that was added or removed is <ins> or <del>, so VoiceOver can say which.
    for (const line of all) {
      const mark = line[0];
      lines.append(el(mark === '+' ? 'ins' : mark === '-' ? 'del' : 'div', mark === '+' ? 'plus' : mark === '-' ? 'minus' : '', `${mark} ${line.slice(1)}`));
    }
  });
  return el('section', '', head, lines);
}

function renderChanges() {
  if (!open || document.body.dataset.screen !== 'changes') return;
  const { files, count = 0, added, removed } = open.changes ?? {}, error = open.old || open.gone ? S.changesFailed : open.changesError;
  set($('c-where'), [agents.get(open.id)?.workspace, count && S.files(count)].filter(Boolean).join(' · '));
  countsIn($('changes').querySelector('.who'), ...(count ? [added, removed] : []));
  if ($('c-files').files !== files) {
    const sig = JSON.stringify([open.id, files]);
    if ($('c-files').sig !== sig) $('c-files').replaceChildren(...(files ?? []).map(fileNode));
    Object.assign($('c-files'), { sig, files });
  }
  const note = !online ? (phoneOff ? S.phoneOffline : S.cantReach(mac)) : files?.length ? error : '';
  set($('c-note'), note ?? '');
  $('c-note').hidden = !note;
  $('c-empty').hidden = !!files?.length;
  set($('c-empty-text'), error || (files ? S.noChanges : S.reading));
  $('c-retry').hidden = !error || open.old || open.gone;
  $('c-retry').disabled = !online;
  renderPull();
}

function renderPull() {
  const pull = open.pull;
  $('c-pull').hidden = !pull;
  if (!pull) return;
  const state = { MERGED: S.merged, CLOSED: S.closed }[pull.state], held = S.heldBy[pull.held];
  set($('c-pull-title'), `#${pull.number} ${pull.title}`);
  set($('c-pull-state'), [state ?? held, !state && S.checks(pull), pull.into && S.into(pull.into)].filter(Boolean).join(' · '));
  $('c-merge').hidden = !!state || !pull.head;
  $('c-merge').disabled = !!held || !online;
}

/** Asks before it merges: the ways GitHub has, as the Mac's Merge… lists them, one of which goes ahead. */
function askMerge() {
  const mine = open, pull = mine.pull, question = asked = {};
  $('act-error').textContent = '';
  set($('act-title'), S.mergePull(pull.number, pull.into));
  set($('act-runs'), pull.failed ? S.checks(pull) : '');
  $('act-yes').hidden = true;
  const buttons = Object.entries(S.mergeWays).map(([method, title]) => {
    const button = el('button', '', title);
    button.type = 'button';
    button.onclick = async () => {
      for (const one of buttons) one.disabled = true;
      let failure = '';
      try { await kelp.merge(mine.id, pull, method); } catch (error) { failure = error.message || S.failed(mac); }
      if (!failure) pull.state = 'MERGED';
      if (open === mine) { render(); readPull(); }
      if (asked !== question) return;
      if (!failure) $('act').close();
      $('act-error').textContent = failure;
      for (const one of buttons) one.disabled = false;
    };
    return button;
  });
  $('act-list').replaceChildren(...buttons);
  $('act').showModal();
}
$('a-changes').onclick = () => { if (open) location.hash = 'changes=' + encodeURIComponent(open.id); };
$('c-back').onclick = () => { location.hash = open ? encodeURIComponent(open.id) : ''; };
$('c-retry').onclick = () => countChanges(true, true);
$('c-merge').onclick = askMerge;

// ---- a panel

function openPanel(project, id) {
  panel = { project, id, rows: [], error: '', note: '' };
  $('p-rows').replaceChildren();
  $('p-rows').sig = '';
  screen('panel');
  $('p-body').scrollTop = 0;
  const mine = panel;
  // Only a wait worth a word gets one, a second in.
  setTimeout(() => { mine.slow = true; if (panel === mine) renderPanel(); }, 1000);
  readPanel();
}
function closePanel() {
  if (!panel) return;
  clearTimeout(panel.timer);
  panel.reading?.abort();
  panel = null;
  $('act').close();
}

/** Runs the panel's command on the Mac and shows its rows, then again as often as the panel says while it is looked at.
    Closed, or with the page in the background, it runs nothing. */
async function readPanel() {
  const mine = panel;
  if (!mine || mine.reading || !online || document.hidden) return;
  clearTimeout(mine.timer);
  const reading = mine.reading = new AbortController();
  try {
    const { rows, all, error, empty, refresh } = await kelp.panel(mine.project, mine.id, reading.signal);
    mine.error = S.sentence(error ?? '');
    // A failed refresh leaves the rows that were there, under a line that says why.
    if (!error) Object.assign(mine, { rows, all, empty });
    mine.refresh = refresh;
  } catch (error) {
    mine.error = error.message || S.failed(mac);
  }
  mine.reading = null;
  mine.answered = true;
  if (panel !== mine) return;
  // Each run goes over the network: at most one in five seconds.
  if (mine.refresh > 0) mine.timer = setTimeout(readPanel, Math.max(mine.refresh, 5) * 1000);
  renderPanel();
}

function renderPanel() {
  if (!panel) return;
  const { rows, all, error, empty, note, answered, slow } = panel;
  set($('p-title'), panels.find(one => one.id === panel.id)?.title ?? '');
  set($('p-project'), projects.find(one => one.id === panel.project)?.name ?? '');
  const says = !online ? (phoneOff ? S.phoneOffline : S.cantReach(mac)) : rows.length && error ? error : note;
  set($('p-note'), says);
  $('p-note').hidden = !says;
  const sig = JSON.stringify(rows);
  if ($('p-rows').sig !== sig) {
    $('p-rows').sig = sig;
    $('p-rows').replaceChildren(...rows.map(row => {
      const words = el('span', '', row.title, row.subtitle && el('small', '', row.subtitle));
      const item = el(row.actions.length ? 'button' : 'div', 'item', row.status && el('span', 'dot ' + row.status), words);
      if (row.actions.length) {
        item.type = 'button';
        item.onclick = () => pickAction(row);
      }
      return el('li', '', item);
    }));
  }
  $('p-more').hidden = !(all > rows.length);
  set($('p-more'), S.firstRows(rows.length, all));
  $('p-empty').hidden = rows.length > 0 || !(answered || slow);
  set($('p-empty-text'), !answered ? S.running : error ? S.listFailed : empty || S.nothingHere);
  set($('p-empty-why'), answered ? error : '');
}
$('p-back').onclick = () => { location.hash = ''; };
$('p-refresh').onclick = () => { if (panel) { panel.note = ''; renderPanel(); readPanel(); } };

/** A row was tapped: its one action is asked at once, several are listed first. */
function pickAction(row) {
  $('act-error').textContent = '';
  if (row.actions.length === 1) askAction(row, row.actions[0]);
  else {
    set($('act-title'), row.title);
    set($('act-runs'), '');
    asked = null;
    $('act-yes').hidden = true;
    $('act-list').replaceChildren(...row.actions.map(action => {
      const button = el('button', '', action.title);
      button.type = 'button';
      button.onclick = () => askAction(row, action);
      return button;
    }));
  }
  $('act').showModal();
}

let asked = null;   // the question the sheet shows: an answer that comes after another one was asked leaves that alone
/** Asks before anything runs, with the command it runs, also where the Mac wouldn't ask. */
function askAction(row, action) {
  const mine = panel, question = asked = {}, title = action.title.replace(/(…|\.\.\.)$/, '');
  $('act-list').replaceChildren();
  set($('act-title'), action.asks || S.doTo(title, row.title));
  set($('act-runs'), S.runsOnMac(action.runs));
  set($('act-yes'), title);
  $('act-yes').hidden = $('act-yes').disabled = false;
  $('act-yes').onclick = async () => {
    $('act-yes').disabled = true;
    $('act-error').textContent = '';
    let failure = '';
    try {
      const { error, running } = await kelp.runInPanel(mine.project, mine.id, action, row.item);
      failure = S.sentence(error ?? '');
      mine.note = running ? S.stillRunning : '';
    } catch (error) { failure = error.message || S.failed(mac); }
    if (panel !== mine) return;
    if (!$('act').open || asked !== question) mine.note = failure || mine.note;   // the sheet was put away meanwhile
    else if (failure) {
      $('act-error').textContent = failure;
      $('act-yes').disabled = false;
    } else $('act').close();
    renderPanel();
    readPanel();
  };
}
$('act-no').onclick = () => $('act').close();

// ---- the browser's tabs on the Mac

function openTabs() {
  tabs = { spaces: null, error: '', note: '' };
  $('w-link').value = '';
  $('w-spaces').replaceChildren();
  $('w-spaces').sig = '';
  screen('tabs');
  $('w-body').scrollTop = 0;
  readTabs();
}
function closeTabs() {
  tabs?.reading?.abort();
  tabs = null;
}

async function readTabs() {
  const mine = tabs;
  if (!mine || !online || document.hidden) return;
  mine.reading?.abort();
  const reading = mine.reading = new AbortController();
  try {
    const { spaces } = await kelp.tabs(reading.signal);
    if (mine.reading === reading) Object.assign(mine, { spaces, error: '' });
  } catch (error) {
    if (mine.reading === reading) mine.error = error.message || S.failed(mac);
  }
  if (tabs === mine) renderTabs();
}

/** A tab, as a link that opens the page in this phone's own browser. */
function tabNode({ title, url }) {
  const address = webLink(url);
  if (!address) return null;
  const site = new URL(address).hostname.replace(/^www\./, ''), tile = el('span', 'tile', [...title][0]?.toUpperCase());
  tile.style.setProperty('--hue', hueOf(site));
  tile.setAttribute('aria-hidden', 'true');
  const link = el('a', 'page', tile, el('span', 'page-title', title), el('span', 'page-site', site));
  link.href = address;
  link.target = '_blank';
  link.rel = 'noopener noreferrer';
  return el('li', '', link);
}
function spaceNode(space) {
  const lists = ['pinned', 'open'].filter(kind => space[kind].length).map(kind => {
    const list = el('ul', '', ...space[kind].map(tabNode));
    list.setAttribute('aria-label', S.spaceTabs[kind]);
    return list;
  });
  return el('section', '', el('h2', '', space.name), ...lists);
}

function renderTabs() {
  $('tabs-open').hidden = !hasTabs;
  if (!tabs) return;
  const { spaces, error, note } = tabs;
  set($('w-title'), S.tabsOn(mac));
  const says = !online ? (phoneOff ? S.phoneOffline : S.cantReach(mac)) : error || note;
  set($('w-note'), says);
  $('w-note').hidden = !says;
  const sig = JSON.stringify(spaces ?? []);
  if ($('w-spaces').sig !== sig) {
    $('w-spaces').sig = sig;
    $('w-spaces').replaceChildren(...(spaces ?? []).map(spaceNode));
  }
  $('w-empty').hidden = !spaces || spaces.length > 0;
  $('w-link').placeholder = S.openLink(mac);
  $('w-link').setAttribute('aria-label', S.openLink(mac));
  set($('w-go'), $('w-link').value.trim() ? S.goLink : S.pasteLink);
  $('w-go').disabled = !online || !!tabs.sending;
}

async function sendLink(text) {
  const mine = tabs, link = webLink(text);
  if (!mine || mine.sending) return;
  Object.assign(mine, { error: '', note: link ? '' : S.noLink, sending: !!link });
  renderTabs();
  if (!link) return;
  try {
    await kelp.openTab(link);
    mine.note = S.openedOn(mac);
    if (tabs === mine) $('w-link').value = '';
  } catch (error) { mine.note = error.message || S.failed(mac); }
  mine.sending = false;
  if (tabs !== mine) return;
  renderTabs();
  $('w-body').scrollTop = 0;   // where it says so
  setTimeout(readTabs, 500);   // the Mac has the tab in its list by then
}
$('tabs-open').onclick = () => { location.hash = 'tabs'; };
$('w-back').onclick = () => { location.hash = ''; };
$('w-refresh').onclick = () => { if (tabs) { tabs.note = ''; renderTabs(); readTabs(); } };
$('w-link').oninput = () => { if (tabs) tabs.note = ''; renderTabs(); };
// The system asks before the page may read the clipboard; where it can't, the field takes the link by hand.
$('w-send').onsubmit = e => {
  e.preventDefault();
  if ($('w-link').value.trim()) return sendLink($('w-link').value);
  const byHand = () => $('w-link').focus();
  navigator.clipboard?.readText ? navigator.clipboard.readText().then(sendLink, byHand) : byHand();
};

// ---- starting an agent in a project

let startIn = null;
/** The sheet, in the project this phone last started a chat in; another is one more tap. */
function openStart() {
  const last = localStorage.getItem('project');
  startIn = projects.find(project => project.id === last) ?? projects[0];
  $('start-project').replaceChildren(...projects.map(project => { const option = el('option', '', project.name); option.value = project.id; return option; }));
  $('start-project').value = startIn.id;
  $('start-kind').replaceChildren(...kinds.map(kind => { const option = el('option', '', kind.name); option.value = kind.id; return option; }));
  // The agent this phone started last, else the one Kelp starts by default (claude, unless the Mac names another).
  const usual = [localStorage.getItem('kind'), kinds.find(kind => kind.default)?.id, 'claude'].find(id => kinds.some(kind => kind.id === id));
  if (usual) $('start-kind').value = usual;
  $('start-error').textContent = '';
  $('start-task').textContent = S.addTask;
  showTasks(startIn);
  $('start').showModal();
  $('start-text').focus();
}
$('new-chat').onclick = openStart;
$('start-project').onchange = () => {
  startIn = projects.find(project => project.id === $('start-project').value) ?? startIn;
  $('start-error').textContent = '';
  showTasks(startIn);
};
/** Its chat is on its way: the next one starts from the same project and agent. */
function started(id) {
  localStorage.setItem('project', startIn.id);
  localStorage.setItem('kind', $('start-kind').value);
  $('start').close();
  location.hash = encodeURIComponent(id);
}

/** The project's open tasks under the field, each with ▶ to start the chosen agent on it, as in Kelp. */
async function showTasks(project) {
  const list = $('start-tasks'), title = $('start-tasks-title');
  list.replaceChildren();
  title.hidden = true;
  let tasks = [];
  try { ({ tasks } = await kelp.tasks(project.id)); } catch { return; }
  if (startIn !== project || !tasks.length) return;
  set(title, S.openTasks);
  title.hidden = false;
  list.replaceChildren(...tasks.map(task => {
    const item = el('li', 'task');
    const words = el('span', 'task-text', task.text);
    const state = task.status ? S.taskStates[task.status] : task.proposed ? '…' : '';
    item.append(words);
    if (state) item.append(el('span', 'task-state' + (task.status === 'waiting' ? ' asks' : ''), state));
    if (!task.status || ['done', 'idle'].includes(task.status)) {
      const run = el('button', 'icon', '▶');
      run.type = 'button';
      run.setAttribute('aria-label', S.runTask($('start-kind').selectedOptions[0]?.textContent || ''));
      run.onclick = async () => {
        run.disabled = true;
        try {
          const { id } = await kelp.runTask(project.id, task, $('start-kind').value);
          started(id);
        } catch (error) {
          $('start-error').textContent = error.message || S.notStarted;
          run.disabled = false;
        }
      };
      item.append(run);
    }
    return item;
  }));
}
$('start-task').onclick = async () => {
  const text = $('start-text').value.trim();
  if (!text) return $('start-text').focus();
  $('start-task').disabled = true;
  try {
    await kelp.addTask(startIn.id, text);
    $('start-text').value = '';
    $('start-error').textContent = S.taskAdded;
    showTasks(startIn);
  } catch (error) {
    $('start-error').textContent = error.message || S.notStarted;
  }
  $('start-task').disabled = false;
};
$('start-no').onclick = () => $('start').close();
$('start-form').onsubmit = async e => {
  e.preventDefault();
  const text = $('start-text').value.trim();
  if (!text || $('start-yes').disabled) return;
  $('start-yes').disabled = true;
  try {
    const { id } = await kelp.start(startIn.id, $('start-kind').value, text);
    $('start-text').value = '';
    started(id);
  } catch (error) {
    $('start-error').textContent = error.message || S.notStarted;
  }
  $('start-yes').disabled = false;
};

/** A conversation's turns: what you asked, what the agent did, what it said, with rows for the `chats` it names. One that
    is `drawn` already, a node by its turn, stays that node. */
function talk(turns, drawn, chats = []) {
  let asked = '', runs = 0;
  return turns.map(turn => {
    const run = turn.role === 'did' && `${asked} ${runs++}`;
    if (turn.role === 'user') [asked, runs] = [turn.at ?? turn.text, 0];
    const node = drawn.get(turn) ?? (run ? didNode(turn, run)
      : turn.role === 'user' ? el('p', 'asked', withoutPaths(String(turn.text ?? '')))
      : el('div', 'said', ...(chats.length ? withChats(said(turn.text), chats) : said(turn.text))));
    node.turn = turn;
    return node;
  });
}
/** Makes what `box` holds `nodes`, and changes only what differs: a selection stays, and so does a block of code
    scrolled sideways or a row under a finger. */
function redraw(box, nodes) {
  nodes.forEach((node, i) => {
    const old = box.childNodes[i];
    if (!old) box.append(node);
    else if (old !== node && !become(old, node)) old.replaceWith(node);
    else Object.assign(old, { turn: node.turn, run: node.run });
  });
  while (box.childNodes.length > nodes.length) box.lastChild.remove();
}
/** Makes the node `old` what `node` is. false where they are of two kinds. */
function become(old, node) {
  if (old.isEqualNode(node) || (old.chat && old.chat === node.chat)) return true;   // a chat's row is filled in later
  if (old.nodeType === Node.TEXT_NODE && node.nodeType === Node.TEXT_NODE) {
    if (node.data.startsWith(old.data)) old.appendData(node.data.slice(old.data.length)); else old.data = node.data;
    return true;
  }
  if (!old.cloneNode().isEqualNode(node.cloneNode())) return false;
  redraw(old, [...node.childNodes]);
  return true;
}
const STEPS = {
  read: 'read', view: 'read', notebookread: 'read',
  edit: 'edited', multiedit: 'edited', write: 'edited', notebookedit: 'edited', apply_patch: 'edited',
  bash: 'ran', shell: 'ran', shell_command: 'ran', exec_command: 'ran', local_shell: 'ran', exec: 'ran',
  grep: 'searched', glob: 'searched', find: 'searched', ls: 'searched', websearch: 'searched', webfetch: 'opened',
};
/** What a step did, else its tool's name; a connector's as the Mac names it ("github: create_issue"). */
const stepWord = tool => S.stepWords[STEPS[tool.toLowerCase()]] ?? tool.replace(/^mcp__/, '').replaceAll('__', ': ');
/** A run of steps in the page's own language, or the line that a note of the Mac's is. */
function didWords({ text, deeds }) {
  if (!deeds?.length || !deeds.every(deed => S.deeds[deed.kind])) return S.note(String(text ?? ''));
  const line = deeds.map(({ kind, count, names }) => S.deeds[kind](count, names?.join(', '))).join(', ');
  return line[0].toUpperCase() + line.slice(1);
}
/** What it did between its words, on one line; a tap opens the steps, where the Mac sends them. `key` is the run's place
    after your message: an open one stays open when the conversation is drawn again. */
function didNode(turn, key) {
  const words = el('span', '', didWords(turn));
  if (!turn.steps?.length) return el('p', 'did', words);
  const node = el('details', 'did', el('summary', '', words, iconNode('back')), el('ul', '', ...turn.steps.map(step =>
    el('li', '', el('b', '', S.notRun[step.notRun] ?? stepWord(step.tool)), el('span', '', step.detail),
      step.failed && !step.notRun && el('i', '', S.stepFailed)))));
  const unfolded = open.unfolded ??= new Set();
  node.run = key;
  node.open = unfolded.has(key);
  node.ontoggle = () => { if (node.open) unfolded.add(node.run); else unfolded.delete(node.run); };
  return node;
}

/** The chats that words of Overview's name, as rows under the paragraph that names them, each once a turn. Where they
    name more than three, only those that ask have one, since the words list them already. */
function withChats(nodes, chats) {
  const own = new Set();
  return nodes.flatMap(node => {
    const words = node.textContent.toLowerCase();
    let named = chats.filter(a => !own.has(a.id) && a.title.length > 3 && words.includes(a.title.toLowerCase()));
    if (named.length > 3) named = named.filter(a => a.status === 'waiting');
    for (const a of named) own.add(a.id);
    return [node, ...named.map(chatRef)];
  });
}
const chatRef = ({ id }) => { const link = el('a', 'chatref'); link.href = '#' + encodeURIComponent(id); link.chat = id; return link; };
/** Overview's conversation: the chats it speaks of are rows, and those it started and hasn't named stand at the end. */
function overviewTalk(turns, drawn, chats) {
  const nodes = talk(turns, drawn, chats);
  const shown = new Set(nodes.flatMap(node => [...node.querySelectorAll('.chatref')].map(link => link.chat)));
  const rest = chats.filter(a => a.origin === open.id && !shown.has(a.id));
  return rest.length ? [...nodes, el('div', 'refs', ...rest.map(chatRef))] : nodes;
}
/** What a chat does now, in a few words, for its row in Overview's conversation. */
function doing(a) {
  const asked = permit(a.ask), plan = planOf(a);
  return asked?.[1] ? S.wantsTo(S.verbs[asked[2]], asked[1])
    : a.ask ? asked?.[0] ?? S.sentence(a.ask.text)
    : a.limit ? S.limitWord(a.limit.kind)
    : a.status === 'error' ? a.summary || S.status.error
    : a.status === 'working' ? failingOf(a) ?? (plan ? planLine(plan) : a.running || S.sentence(a.summary) || S.status.working)
    : S.status[a.status];
}
/** Draws each of those rows as its chat is now; one whose chat is gone goes. */
function renderChatRefs() {
  for (const link of $('a-reply').querySelectorAll('.chatref')) {
    const a = agents.get(link.chat), sig = JSON.stringify(a ?? null);
    if (link.sig === sig) continue;
    link.sig = sig;
    link.hidden = !a;
    if (!a) continue;
    link.dataset.ink = inkOf(a);
    link.replaceChildren(logoNode(a.agent, a.agentName, inkOf(a), planOf(a)),
      el('span', '', el('span', 'name', a.title || a.agentName || ''), el('span', 'says', [a.project, doing(a)].filter(Boolean).join(' · '))));
  }
}

/** What the agent said, each code block with Copy on it. */
function said(text) {
  const nodes = kelp.replyNodes(text);
  for (const node of nodes) {
    for (const pre of node.localName === 'pre' ? [node] : node.querySelectorAll?.('pre') ?? []) {
      const box = el('div', 'code');
      pre.replaceWith(box);
      box.append(pre, copyButton(() => pre.textContent));
      if (node === pre) nodes[nodes.indexOf(pre)] = box;
    }
  }
  return nodes;
}
function copyButton(text) {
  const button = el('button', 'copy', S.copy);
  button.type = 'button';
  button.onclick = () => navigator.clipboard?.writeText(text()).catch(() => {});
  return button;
}

/** How many turns at the end of `after` weren't in `before`: the new ones under a reader who scrolled up. */
function added(before, after) {
  const had = new Set(before.map(turn => JSON.stringify(turn)));
  let at = after.length;
  while (at > 0 && !had.has(JSON.stringify(after[at - 1]))) at--;
  return after.length - at;
}

const nearEnd = body => body.scrollHeight - body.clientHeight - body.scrollTop <= 24;

function renderAgent() {
  if (!open) return;
  const a = agents.get(open.id);
  const body = $('a-body');
  const overview = !!a && a === overviewChat();
  $('agent').classList.toggle('overview', overview);
  // The chats its words can name; another title or another chat draws the conversation again.
  const chats = overview ? [...agents.values()].filter(other => other !== a && other.title) : [];
  const names = overview && open.turns ? JSON.stringify(chats.map(other => [other.id, other.title, other.origin === a.id])) : '';
  const content = names ? open.content + names : open.content;
  const changed = open.shown !== content;
  const followTurns = open.turns && nearEnd(body);   // asked before anything here changes the room it has
  const ended = open.gone || a?.status === 'exited';
  const off = !online || busy.has(open.id);

  // Its tab, as on the Mac: the logo with its state's mark, the name in its state's ink (the word for VoiceOver), then
  // the project and the branch.
  set($('a-title'), overview ? S.overview : a?.title || a?.agentName || '');
  const ink = a ? inkOf(a) : '';
  document.querySelector('#agent .who').dataset.ink = ink;
  const logo = JSON.stringify([overview, a?.agent, a?.agentName, ink, planOf(a)]);
  if ($('a-logo').sig !== logo) {
    $('a-logo').sig = logo;
    $('a-logo').replaceChildren(...(overview ? [iconNode('board')] : a ? logoNode(a.agent, a.agentName, ink, planOf(a)).childNodes : []));
  }
  const needsYou = overview && ink === 'asks';
  $('a-word').className = needsYou ? 'word' : 'sr';
  set($('a-word'), !a ? '' : needsYou ? S.counts.waiting(1) : a.limit ? S.limitWord(a.limit.kind) : S.status[a.status]);
  const where = JSON.stringify([a?.project, a?.workspace]);
  if ($('a-where').sig !== where) {
    $('a-where').sig = where;
    $('a-where').replaceChildren(...(a?.project ? [el('span', '', a.project)] : []),
      ...(a?.workspace ? [iconNode('branch'), el('span', '', a.workspace)] : []));
  }
  const calls = !!a?.ask && !ended;
  const working = a?.status === 'working' && !ended;
  sendOrStop();
  $('a-more').hidden = !manages || !a || a.bot || overview;
  const terminal = inTerminal();
  $('agent').classList.toggle('terminal', terminal);
  $('a-screen').hidden = !terminal;
  $('keys').hidden = !terminal || ended;
  for (const key of $('keys').children) key.disabled = !online;

  const failure = open.gone ? null : open.readFailure;
  const asWritten = open.translate?.on && open.translate.left ? S.notTranslated[open.translate.off] : null;
  $('a-offline').hidden = online && !failure && !asWritten;
  set($('a-offline-text'), online ? failure?.message ?? asWritten ?? '' : phoneOff ? S.phoneOffline : S.cantReach(mac));
  renderTranslate();
  $('a-retry').hidden = !online || !failure?.attempt;
  $('a-retry').disabled = !!open.detailRead;

  $('a-limit').hidden = !a?.limit;
  if (a?.limit) {
    const at = a.continueAt && new Date(a.continueAt).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    set($('a-limit'), S.limit(a.limit.kind, a.limit.resets) + (at ? S.continues(at) : ''));
  }

  // A permission: what it would do, whole, with Allow and Deny. A question: its answers, or your own words.
  const asked = permit(a?.ask), question = calls && a.ask.kind === 'question';
  $('a-ask').hidden = !calls || question;
  set($('a-ask-lead'), asked ? asked[0] : S.sentence(a?.ask?.text ?? ''));
  set($('a-ask-text'), asked?.[1] ?? '');
  $('a-ask-text').hidden = !asked?.[1];
  $('a-ask-buttons').hidden = a?.ask?.kind !== 'permission';
  set($('a-allow'), allowWord(asked));
  set($('a-deny'), denyWord(a?.ask));
  $('a-allow').onclick = () => a && choose(a, 'allow');
  $('a-deny').onclick = () => a && choose(a, 'deny');
  // This Session, where the agent offers it, and what it would allow.
  const session = calls && a.ask.kind === 'permission' ? a.ask.session : null;
  $('a-session').hidden = $('a-ask-hint').hidden = !session;
  $('a-session').onclick = () => a && choose(a, 'session');
  set($('a-ask-hint'), session ? S.sessionHint(session) : '');
  const sheet = question && a.ask.questions ? sheetOf(a) : null;
  renderSheet(sheet && a, sheet, off);
  $('a-question').hidden = !question || !!sheet;
  set($('a-question'), question ? told(a.ask.text) : '');
  // The command it asks about, whole, and what else the agent says of it.
  for (const [id, words] of [['a-about', a?.ask?.whole], ['a-about-note', told(a?.ask?.note)]]) {
    $(id).hidden = !question || !words;
    set($(id), question && words || '');
  }
  renderChoices(question ? a : null, off);
  text.placeholder = question && !a.ask.elsewhere && !a.ask.takesMessages ? (a.ask.choices || sheet ? S.orType : S.answer) : overview ? S.askOrStart : a?.agentName ? S.messageTo(a.agentName) : S.message;
  renderLive(working ? a : null);
  renderNext(ended ? null : a);
  const { count = 0, added: plus, removed: minus } = open.changes ?? {};
  $('a-changes').hidden = !count;
  set($('a-changes-files'), S.filesChanged(count));
  $('a-changes').setAttribute('aria-label', `${S.filesChanged(count)}, +${plus ?? 0} −${minus ?? 0}`);   // the plan leaves no room for the words
  countsIn($('a-changes'), plus, minus);
  renderPhotos();
  $('a-allow').disabled = $('a-deny').disabled = $('a-session').disabled = off;
  set($('a-ask-note'), notes.get(open.id) ?? '');

  // Follow new turns while the reader is at the end; above it, count them on "↓ N new".
  if (changed) {
    if (!open.turns || !open.seenTurns || followTurns) [open.seenTurns, open.unseen] = [open.turns, 0];
    else open.unseen = added(open.seenTurns, open.turns);
    const drawn = new Map(open.names === names ? [...$('a-reply').children].map(node => [node.turn, node]) : []);
    [open.shown, open.names] = [content, names];
    $('a-reply').classList.toggle('talk', !!open.turns);
    if (open.turns) redraw($('a-reply'), overview ? overviewTalk(open.turns, drawn, chats) : talk(open.turns, drawn));
    else $('a-reply').replaceChildren(...(open.unreadable ? [el('p', 'dim', S.unreadable)] : said(open.reply)));
  }
  if (overview) renderChatRefs();
  $('a-new').hidden = !open.unseen;
  set($('a-new'), open.unseen ? S.newBelow(open.unseen) : '');

  $('a-ended').hidden = !ended;
  $('composer').hidden = ended;
  $('quick').hidden = !(a && (a.status === 'done' || a.status === 'error') && !a.ask && !a.limit && !overview && !photos.has(a.id));
  $('send').disabled = $('quick-continue').disabled = $('quick-good').disabled = !!sending || !online;
  $('photo').hidden = !!a?.bot;
  $('photo').disabled = !!sending || !online;
  if (followTurns) body.scrollTop = body.scrollHeight;
}

/** What the agent says as it asks, in the reader's language once the Mac has all of it. Its own words go back. */
const told = words => open?.translate?.on && open.translate.told?.[words] || S.sentence(words);
/** An answer's words, and whether its agent marks it as the one it would pick ("Redis (Recommended)"). */
function answerOf(label) {
  const words = label.replace(/\s*\(recommended\)\s*$/i, '');
  return { words: told(words), recommended: words !== label };
}
/** A question's answers as rows, numbered as in the agent's own menu, each with what it means; typing still answers.
    The mark of the one its agent would pick stands apart, and the label goes back whole. */
function renderChoices(a, off) {
  const box = $('a-choices'), choices = a?.ask.choices ?? [], note = a && notes.get(a.id);
  const notesOf = a?.ask.notes ?? [], keys = a?.ask.keys;
  const sig = JSON.stringify([a?.id, a?.ask.text, choices, notesOf, keys, off, note, open?.translate?.told]);
  box.hidden = !choices.length;
  if (box.sig === sig) return;
  box.sig = sig;
  box.replaceChildren(...choices.map((label, i) => {
    const { words, recommended } = answerOf(label), button = answerButton(a, label, '');
    button.append(...[el('b', '', keys?.[i] ?? String(i + 1)), el('span', '', words), recommended && el('i', '', S.recommended),
      notesOf[i] && el('small', '', told(notesOf[i]))].filter(Boolean));
    return button;
  }), ...(note ? [el('p', 'note', note)] : []));
}

/** The answers so far to a dialog of several questions, kept while it stands: the options ticked in each, or your own
    words in their place. Another dialog starts afresh. */
function sheetOf(a) {
  const key = JSON.stringify(a.ask.questions);
  if (sheets.get(a.id)?.key !== key) sheets.set(a.id, { key, at: 0, given: a.ask.questions.map(() => ({ ticked: new Set(), own: '' })) });
  return sheets.get(a.id);
}
const answersIn = (question, { ticked, own }) => (own ? [own] : question.options.filter((_, i) => ticked.has(i)).map(option => option.label));
/** Goes on to the next question, or sends every answer after the last. */
function goOn(a) {
  const sheet = sheetOf(a), { questions } = a.ask;
  if (!answersIn(questions[sheet.at], sheet.given[sheet.at]).length) return;
  if (sheet.at < questions.length - 1) { sheet.at++; renderAgent(); return; }
  const answers = Object.fromEntries(questions.map((question, i) => [question.question, answersIn(question, sheet.given[i])]));
  answering(a, () => kelp.answer(a.id, answers));
}
/** What you typed answers the question that is shown. */
function sayInSheet(a, words) {
  if (!words.trim() || busy.has(a.id) || !online) return;
  const sheet = sheetOf(a);
  sheet.given[sheet.at] = { ticked: new Set(), own: words.trim() };
  text.value = '';
  text.dispatchEvent(new Event('input'));
  goOn(a);
}
function renderSheet(a, sheet, off) {
  const box = $('a-sheet'), note = a && notes.get(a.id);
  box.hidden = !a;
  const sig = a ? JSON.stringify([a.id, sheet.key, sheet.at, [...sheet.given[sheet.at].ticked], sheet.given[sheet.at].own, off, note, open?.translate?.told]) : '';
  if (box.sig === sig) return;
  box.sig = sig;
  if (!a) return box.replaceChildren();
  const { questions } = a.ask, question = questions[sheet.at], given = sheet.given[sheet.at], last = sheet.at === questions.length - 1;
  const name = `sheet-${sheet.at}`, focused = box.contains(document.activeElement) ? document.activeElement.value : null;
  const button = (words, cls, disabled, go) => {
    const node = el('button', cls, words);
    node.type = 'button';
    node.disabled = disabled;
    node.onclick = go;
    return node;
  };
  const options = el('fieldset', '',
    el('legend', '', questions.length > 1 && el('span', 'quiet', S.ofQuestions(sheet.at + 1, questions.length)), told(question.question)),
    ...question.options.map((option, i) => {
      const input = el('input');
      input.type = question.several ? 'checkbox' : 'radio';
      input.name = name;
      input.value = i;
      input.checked = !given.own && given.ticked.has(i);
      input.disabled = off;
      input.onchange = () => {
        if (!question.several) given.ticked.clear();
        given.own = '';
        if (input.checked) given.ticked.add(i); else given.ticked.delete(i);
        renderAgent();
      };
      const { words, recommended } = answerOf(option.label);
      return el('label', '', input,
        el('span', '', recommended ? `${words} (${S.recommended})` : words, option.about && el('small', '', told(option.about))));
    }),
    given.own && el('p', 'own', given.own));
  box.replaceChildren(options, el('div', 'answer',
    questions.length > 1 && button(S.previous, '', off || sheet.at === 0, () => { sheet.at--; renderAgent(); }),
    button(last ? S.send : S.nextOne, 'primary', off || !answersIn(question, given).length, () => goOn(a))),
    ...(note ? [el('p', 'note', note)] : []));
  if (focused != null) box.querySelector(`input[value="${CSS.escape(focused)}"]`)?.focus();
}

/** A picture sent with a message shown as a word: its path, as the Mac names it, or the marks its agent put for it at
    the start ("[Image #1]"). */
const withoutPaths = words => words.replace(/@?\/\S*\/kelp-\w{8}\.(?:jpg|png)/g, `[${S.photo}]`)
  .replace(/^(?:\s*\[(?:Image #?\d+|image: [^\]\n]+)\])+/, marks => marks.replace(/\[[^\]]+\]/g, `[${S.photo}]`));
/** What waits, over the field: for the turn's end, or for the user to send it. */
function renderNext(a) {
  const box = $('a-next'), next = a?.next ?? [], held = a?.held ?? 0, still = !!a && moving.has(a.id);
  const sig = JSON.stringify([a?.id, next, held, still, online, !!a?.ask, a?.status]);
  box.hidden = !next.length;
  if (box.sig === sig) return;
  box.sig = sig;
  box.replaceChildren(...next.map((words, i) => {
    const goesIn = a.status === 'working' && i >= held;
    const move = (label, now, off) => {
      const button = el('button', '', label);
      button.type = 'button';
      button.disabled = still || !online || off;
      button.onclick = () => moveHeld(a.id, words, now);
      return button;
    };
    return el('li', '', el('div', '', el('p', '', withoutPaths(words)), el('small', '', goesIn ? S.held : S.heldOver)),
      move(S.sendNow, true, !!a.ask), move(S.takeBack, false));
  }));
}
/** The pictures that go with the next message, each with a cross to leave it out. */
function renderPhotos() {
  const box = $('photos'), mine = photos.get(open.id) ?? [];
  box.hidden = !mine.length;
  const sig = JSON.stringify([open.id, mine.map(picture => picture.address), !!sending]);
  if (box.sig === sig) return;
  box.sig = sig;
  const id = open.id;
  box.replaceChildren(...mine.map(picture => {
    const image = new Image(), button = el('button', '', image, iconNode('close'));
    image.src = picture.address;
    image.alt = '';
    button.type = 'button';
    button.disabled = !!sending;
    button.setAttribute('aria-label', S.removePhoto);
    button.onclick = () => removePhoto(id, picture);
    return button;
  }));
}

/** While it works: its plan over the field (how much is done and the step under way, the steps after a tap), and what it
    runs or does now as the conversation's last line, with how long it has worked. */
function renderLive(a) {
  const plan = planOf(a), box = $('a-live');
  $('a-run').hidden = !a;
  tick();
  box.hidden = !plan;
  if (!plan) return;
  box.classList.toggle('spread', !!open.spread);
  $('a-live-head').setAttribute('aria-expanded', !!open.spread);
  $('a-steps').hidden = !open.spread;
  const steps = JSON.stringify(plan);
  if (box.sig === steps) return;
  box.sig = steps;
  const now = plan.findIndex(step => step.state === 'now');
  $('a-live-text').replaceChildren(el('b', '', S.planCount(plan.filter(step => step.state === 'done').length, plan.length)),
    ...(now < 0 ? [] : [plan[now].text]));
  // Six lines at most: five steps around the one under way, then how many more.
  const from = plan.length > 6 ? Math.max(0, Math.min(now - 3, plan.length - 5)) : 0;
  const shown = plan.slice(from, plan.length > 6 ? from + 5 : undefined), rest = plan.length - from - shown.length;
  $('a-steps').replaceChildren(...shown.map(step => el('li', step.state, el('span', '', step.text))),
    ...(rest > 0 ? [el('li', 'rest', el('span', '', S.planMore(rest)))] : []));
}

const clock = s => (s >= 3600 ? `${s / 3600 | 0}h ${(s / 60 | 0) % 60}m` : `${s / 60 | 0}:${String(s % 60).padStart(2, '0')}`);
/** What it does and how long it has been working, as m:ss, and when a request that failed is sent again: all on screen
    that moves each second. */
function tick() {
  const a = open && agents.get(open.id);
  if (!a || $('a-run').hidden) return;
  set($('a-live-time'), clock(Math.max(0, (Date.now() - Date.parse(a.statusAt)) / 1000 | 0)));
  const wait = Math.ceil((Date.parse(a.failing?.again) - Date.now()) / 1000);   // NaN while it is on its way
  set($('a-run').firstChild, a.failing ? `${failingOf(a)}\n${S.again(wait > 0 && clock(wait))}`
    : a.running || S.sentence(a.summary) || S.status.working);
  $('a-run').classList.toggle('fails', !!a.failing);
}
setInterval(() => { tick(); loadOpen(); readScreen(); }, 1000);

function render() {
  noteAsks();
  renderList();
  renderAgent();
  renderChanges();
  renderPanel();
  renderTabs();
  if (paired && document.visibilityState === 'visible') {
    const waiting = [...agents.values()].filter(a => a.status === 'waiting').length;
    navigator.setAppBadge?.(waiting)?.catch(() => {});
  }
}
setInterval(() => paired && renderList(), 30000);   // the times in the rows

// ---- the field

const text = $('text');
function grow() {
  text.style.height = 'auto';
  text.style.height = text.scrollHeight + 'px';
}
/** Stop stands in Send's place while the agent works and there is nothing to send. */
function sendOrStop() {
  const a = agents.get(open.id), halts = stops && !a?.bot && a?.status === 'working' && !open.gone && !text.value && !photos.has(a.id);
  $('stop').hidden = !halts;
  $('send').hidden = halts;
  $('stop').disabled = stopping || !online;
}
text.addEventListener('input', () => {
  grow();
  if (!open) return;
  sendOrStop();
  if (sending?.id === open.id) sending.clearDraft = false;
  // Kept on the phone, not for this visit only: a draft survives iOS closing the app.
  if (text.value) localStorage.setItem('draft:' + open.id, text.value);
  else localStorage.removeItem('draft:' + open.id);
});
$('send-form').addEventListener('submit', e => {
  e.preventDefault();
  const a = open && agents.get(open.id);
  if (a?.ask && cameJustNow(a.id)) return;   // the words stay in the field
  if (a?.ask?.questions) sayInSheet(a, text.value); else send(text.value, true);
});
text.addEventListener('keydown', e => {
  if (e.key !== 'Enter' || e.shiftKey || e.isComposing || !(keyboard.matches || e.metaKey)) return;
  e.preventDefault();
  $('send-form').requestSubmit();
});
// Escape goes back to the list, as the back button does, unless a sheet is open (it closes that itself).
addEventListener('keydown', e => {
  if (e.key === 'Escape' && (open || panel || tabs) && !document.querySelector('dialog[open]'))
    location.hash = document.body.dataset.screen === 'changes' ? encodeURIComponent(open.id) : '';
});
// The window crossed the width: the list beside the agent, or under it again.
wide.addEventListener('change', () => screen(document.body.dataset.screen));
$('quick-continue').onclick = () => send(S.quickContinue[1]);
$('quick-good').onclick = () => send(S.quickGood[1]);
$('back').onclick = () => { location.hash = ''; };
$('offline-retry').onclick = again;   // at once, rather than when the wait between tries runs out
$('a-retry').onclick = () => loadOpen(true);
$('a-new').onclick = () => {
  const body = $('a-body');
  body.scrollTo({ top: body.scrollHeight, behavior: reduceMotion.matches ? 'auto' : 'smooth' });
};
// Back at the end, the new turns are read.
$('a-body').addEventListener('scroll', () => {
  if (open?.unseen && nearEnd($('a-body'))) {
    [open.unseen, open.seenTurns] = [0, open.turns];
    $('a-new').hidden = true;
  }
}, { passive: true });
// The second tap of a double tap on Send lands on Stop, which has just taken its place.
$('stop').onclick = () => { if (performance.now() - sentAt > 700) stop(); };
$('a-live-head').onclick = () => { open.spread = !open.spread; renderAgent(); };
$('photo').onclick = () => $('photo-file').click();
$('photo-file').onchange = () => {
  const files = [...$('photo-file').files];
  $('photo-file').value = '';   // the same picture can be chosen again
  addPhotos(files);
};

// The keyboard covers the bottom of the layout, not of what is seen: the page takes the height that is seen.
const seen = window.visualViewport;
function fit() {
  document.documentElement.style.setProperty('--seen', seen.height + 'px');
  if (seen.scale === 1) scrollTo(0, 0);
}

// The foot grows (a plan, a question, a longer message): a reader at the end stays there.
let following = false;
$('a-body').addEventListener('scroll', () => { following = !!open?.turns && nearEnd($('a-body')); }, { passive: true });
const follows = new ResizeObserver(() => { if (following) $('a-body').scrollTop = $('a-body').scrollHeight; });
follows.observe($('a-body'));
follows.observe($('a-run'));   // the last line, which comes and goes with the agent's work
seen?.addEventListener('resize', fit);
seen?.addEventListener('scroll', fit);

// ---- iOS motion

// A hairline under the bar once the list scrolls under it.
$('list').addEventListener('scroll', () => $('list').classList.toggle('scrolled', $('list').scrollTop > 0), { passive: true });

// Back from the screen's left edge, as a pushed view goes back. Safari has its own edge swipe (it goes back through
// the hash), so only the Home Screen app, which has none, gets this one.
if (standalone) for (const pane of [$('agent'), $('panel'), $('tabs'), $('changes')]) {
  const under = $(pane.id === 'changes' ? 'agent' : 'list');
  let from = null;
  pane.addEventListener('touchstart', e => {
    const t = e.touches[0];
    from = e.touches.length === 1 && t.clientX < 24 ? { x: t.clientX, y: t.clientY, at: e.timeStamp, dx: 0, on: false } : null;
  }, { passive: true });
  pane.addEventListener('touchmove', e => {
    if (!from) return;
    const t = e.touches[0], dx = t.clientX - from.x;
    if (!from.on && Math.abs(t.clientY - from.y) > Math.abs(dx)) { from = null; return; }   // a scroll, not a swipe
    from.on = true;
    from.dx = Math.max(0, dx);
    const share = from.dx / innerWidth;
    pane.style.transition = under.style.transition = 'none';
    pane.style.transform = `translateX(${from.dx}px)`;
    under.style.transform = `translateX(${-30 * (1 - share)}%)`;
  }, { passive: true });
  pane.addEventListener('touchend', e => {
    if (!from?.on) { from = null; return; }
    const fast = from.dx / Math.max(1, e.timeStamp - from.at) > 0.5, back = from.dx > innerWidth / 3 || fast;
    from = null;
    pane.style.transition = under.style.transition = '';
    pane.style.transform = back ? 'translateX(100%)' : '';
    under.style.transform = back ? 'translateX(0)' : '';
    if (!back) return;
    const leave = e => {
      if (e && e.target !== pane) return;   // a transition of something inside it, not of the pane
      pane.removeEventListener('transitionend', leave);
      clearTimeout(late);
      swiped = true;
      location.hash = pane.id === 'changes' && open ? encodeURIComponent(open.id) : '';
    };
    pane.addEventListener('transitionend', leave);
    const late = setTimeout(leave, 500);   // a pane already at the edge has no transition to end
  });
}

// ---- notifications

const pushable = 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
// Limit: an iPad asking for the desktop site calls itself a Mac and gets "not available" in place of the hint.
const needsHome = ios && !standalone;   // Web Push on iOS exists only for a page on the Home Screen
// Registered even where there is no push: it also keeps the page for a launch with no network.
const registration = 'serviceWorker' in navigator ? navigator.serviceWorker.register('/sw.js').catch(() => null) : null;

let pushWork = Promise.resolve(), pushOn = false, pushProblem = '';
// What this phone wants to hear of while pushes are on. The Mac is told at each reconnect.
const wants = { asks: true, finishes: false, ...JSON.parse(localStorage.getItem('push-wants') ?? '{}') };

// Reconnects and taps share one queue so an old registration cannot undo a newer choice.
function changePush(wanted) {
  pushWork = pushWork.then(async () => {
    pushProblem = '';
    let renewing = false;
    try {
      const reg = await registration;
      if (!reg?.pushManager) return;
      let sub = await reg.pushManager.getSubscription();
      if (wanted === false) {
        if (sub) { await kelp.unsubscribe(sub.endpoint); await sub.unsubscribe(); }
        pushOn = false;
        return;
      }
      pushOn = false;
      if (!sub && !wanted) return;
      const { key } = await kelp.pushKey();
      const bytes = Uint8Array.from(atob(key.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));
      const current = new Uint8Array(sub?.options?.applicationServerKey);
      if (sub && (bytes.length !== current.length || !bytes.every((byte, i) => byte === current[i]))) {
        await sub.unsubscribe();
        sub = null;
        // Without a tap the browser may refuse the new subscription: then the switch says to turn it on again.
        renewing = !wanted;
      }
      sub ??= await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes });
      await kelp.subscribe({ ...sub.toJSON(), ...wants });
      pushOn = true;
    } catch (error) { pushProblem = renewing ? S.pushRenew : error?.status === 0 ? S.failed(mac) : S.pushFailed; }
  });
  return pushWork;
}

async function renderPush() {
  await pushWork;
  let state = pushProblem || S.pushWhen, can = true;
  if (needsHome) [state, can] = [S.addToHome, false];
  else if (!pushable || !(await registration)) [state, can] = [S.pushUnavailable, false];
  else if (Notification.permission === 'denied') [state, can] = [S.pushBlocked, false];
  set($('push-state'), state);
  $('push-toggle').hidden = !can;
  $('push-toggle').checked = can && pushOn && wants.asks;
  $('finish').hidden = !can || !manages;
  $('finish-toggle').checked = pushOn && wants.finishes;
}

for (const [id, kind] of [['push-toggle', 'asks'], ['finish-toggle', 'finishes']]) $(id).onclick = async () => {
  const on = $(id).checked, before = { ...wants };
  // Asking for permission has to be the first thing the tap does, or Safari refuses it.
  const asked = on && !pushOn ? Notification.requestPermission() : 'granted';
  if (!pushOn) wants.asks = wants.finishes = false;   // both show off: only the one tapped goes on
  wants[kind] = on;
  $('push-toggle').disabled = $('finish-toggle').disabled = true;
  try {
    if (await asked === 'granted') await changePush(wants.asks || wants.finishes);
    else Object.assign(wants, before);
  } catch { pushProblem = S.pushFailed; }
  if (pushProblem) Object.assign(wants, before);
  localStorage.setItem('push-wants', JSON.stringify(wants));
  $('push-toggle').disabled = $('finish-toggle').disabled = false;
  renderPush();
};

// A tapped notification, while the page is already open: the service worker says which agent.
navigator.serviceWorker?.addEventListener('message', e => {
  if (typeof e.data?.agent === 'string') location.hash = encodeURIComponent(e.data.agent);
});

if (needsHome && !localStorage.getItem('home-hint-closed')) $('home-hint').hidden = false;
$('home-hint-close').onclick = () => {
  localStorage.setItem('home-hint-closed', '1');
  $('home-hint').hidden = true;
};

// ---- menu

const menu = $('menu'), confirm = $('confirm');
$('menu-open').onclick = () => {
  set($('menu-mac'), mac || 'Kelp');
  set($('menu-link-text'), online ? S.connected : S.outOfReach);
  renderPush();
  menu.showModal();
};
for (const dialog of [menu, confirm, $('start'), $('act'), $('chat-menu'), $('rename')]) {
  dialog.addEventListener('click', e => { if (e.target === dialog) dialog.close(); });   // a tap outside
}
/** Asks before `work`, which closes the sheet when it is done; what goes wrong is said there. */
function askFirst(question, yes, work) {
  set($('confirm-text'), question);
  set($('confirm-yes'), yes);
  $('confirm-error').textContent = '';
  $('confirm-yes').onclick = async () => {
    $('confirm-yes').disabled = true;
    try {
      await work();
      confirm.close();
    } catch (e) {
      if (e.status !== 401) $('confirm-error').textContent = e.message || S.failed(mac);
    }
    $('confirm-yes').disabled = false;
  };
  confirm.showModal();
}
$('confirm-no').onclick = () => confirm.close();
$('disconnect').onclick = () => {
  menu.close();
  askFirst(S.disconnectAsk(mac), S.disconnectYes, async () => {
    await changePush(false);
    await kelp.unpair();
    showPair(S.scanAgain);
  });
};

// ---- words that never change

for (const [id, words] of Object.entries({
  'a-allow': S.allow, 'a-deny': S.deny, 'a-session': S.session, 'a-ended': S.ended,
  'a-retry': S.retry, 'offline-retry': S.retry,
  'quick-continue': S.quickContinue[0], 'quick-good': S.quickGood[0],
  'menu-title': S.thisPhone, 'push-title': S.pushAsks, 'finish-title': S.pushFinishes, 'finish-state': S.finishWhen,
  'chat-rename': S.rename, 'chat-unread': S.markUnread, 'chat-close': S.closeChat, 'rename-title': S.renameChat, 'disconnect': S.disconnect,
  'confirm-no': S.cancel, 'act-no': S.cancel, 'c-title': S.changes, 'c-merge': S.mergeAsk, 'c-retry': S.retry, 'home-hint-text': S.addToHome, 'w-empty': S.noTabs,
  'start-title': S.newChat, 'start-project-label': S.project, 'start-kind-label': S.agentKind, 'start-text-label': S.whatToDo,
  'pair-copy': S.copyLink, 'pair-here': S.here, 'pair-paste': S.paste, 'pair-go': S.connect, 'pick': S.pick,
})) $(id).textContent = words;
for (const [id, words] of Object.entries({
  'menu-open': S.menu, 'back': S.back, 'c-back': S.back, 'p-back': S.back, 'p-refresh': S.refresh, 'tabs-open': S.tabs, 'w-back': S.back, 'w-refresh': S.refresh, 'send': S.send, 'ask-send': S.send, 'photo': S.photo, 'home-hint-close': S.close, 'text': S.message, 'stop': S.stop,
  'a-more': S.menu, 'rename-no': S.cancel, 'rename-yes': S.done, 'start-yes': S.startIt, 'start-no': S.cancel,
})) $(id).setAttribute('aria-label', words);
text.placeholder = S.message;
$('new-chat').lastChild.textContent = S.newChat;
$('pair-steps').replaceChildren(...S.steps.map(step => el('li', '', step)));

// ---- start

function device() {
  const ua = navigator.userAgent;
  const what = ua.match(/iPhone|iPad|Android|Macintosh|Windows|Linux/)?.[0] ?? 'Phone';
  const how = ua.match(/CriOS|FxiOS|Edg|Firefox|Chrome|Safari/)?.[0] ?? 'browser';
  return `${what === 'Macintosh' ? 'Mac' : what}, ${{ CriOS: 'Chrome', FxiOS: 'Firefox', Edg: 'Edge' }[how] ?? how}`;
}

function start(code) {
  // A Home Screen app made from a pairing link starts with that link each time: once paired, it's an old one.
  if (code && kelp.paired(decoded(code).split('.')[0])) {
    pending = code;
    forget();
    return sync();
  }
  if (!code) return sync();
  // In an iPhone's Safari the link stays in the address until you choose: a Home Screen app made now may start
  // with it and pair by itself, and Copy Pairing Link takes it there by hand.
  if (ios && !standalone) return showPair(S.install, 'install');
  usePair(code);
}
start(codeIn(location.hash));
