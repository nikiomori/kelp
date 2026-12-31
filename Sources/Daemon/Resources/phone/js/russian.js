// What Kelp on the Mac says by itself comes in English, whatever the phone speaks. Here it is in Russian, by the whole
// sentence: what an agent said, a command and a tool's name match nothing here and stay as they are.
// Limit: why one of kelpd's methods refused comes in English still, as on the Mac.

const named = what => what.replace(/^“(.+)”$/s, '«$1»').replace(/^the conflict with /, 'конфликт с ');

const SAID = [
  // What a chat does, and what an agent asks that says no more.
  [/^Compacting the conversation…/, 'Сжимает разговор…'],
  [/^No hooks from this agent: its status is read off the screen$/, 'От агента нет хуков: его состояние читается с экрана'],
  [/^Needs your permission$/, 'Нужно ваше разрешение'],
  [/^Needs your answer$/, 'Нужен ваш ответ'],
  [/^Needs a password$/, 'Нужен пароль'],
  // What an agent would change in a database.
  [/^(\d+) rows? of (.+) in (.+)$/s, '$2 в $3, строк: $1'],
  [/^(\d+) rows? in (.+)$/s, '$2, строк: $1'],
  [/^(\d+) statements changing (\d+) rows? in (.+)$/s, '$3, запросов: $1, строк: $2'],
  [/^(\d+) statements in (.+)$/s, '$2, запросов: $1'],
  [/^Allow changing rows(?: of (.+?))? in (.+?)\? Tried just now, it changed (\d+) rows?\.$/s,
    (_, table, database, n) => `Разрешить изменить ${table ? `${table} в ` : ''}${database}? Проба изменила строк: ${n}.`],
  [/^Allow (.+) in (.+)\? Kelp can’t count the rows it changes\.$/s, 'Разрешить $1 в $2? Kelp не может сосчитать, сколько строк это изменит.'],
  // A pull request seen through to its merge.
  [/^#(\d+): a reviewer asked for changes\.$/, '#$1: ревьюер попросил изменений.'],
  [/^#(\d+): (\d+) tries didn’t fix (.+)\.$/s, (_, pr, n, what) => `#${pr}: попыток: ${n}, но не исправлено: ${named(what)}.`],
  [/^#(\d+): the agent stopped and pushed no fix for (.+)\.$/s, (_, pr, what) => `#${pr}: агент остановился и не отправил исправление: ${named(what)}.`],
  [/^#(\d+): the repository’s rules block the merge\.$/, '#$1: слияние не пускают правила репозитория.'],
  // Why the Mac didn't do what was asked.
  [/^This agent is gone\.$/, 'Этого агента уже нет.'],
  [/^The Mac is not answering\.$/, 'Mac не отвечает.'],
  [/^The Mac's keychain is locked\.$/, 'Связка ключей на Mac заблокирована.'],
  [/^Couldn't save this notification setting\.$/, 'Не удалось сохранить настройку уведомлений.'],
  [/^#(\d+) isn't this chat's pull request any more\.$/, '#$1 больше не пул-реквест этого чата.'],
  [/^This panel is gone\.$/, 'Этой панели больше нет.'],
  [/^The panel changed\. Check it and try again\.$/, 'Панель изменилась. Посмотрите её и попробуйте ещё раз.'],
  [/^The list's command took over (\d+) seconds\.$/, 'Команда списка не уложилась в $1 с.'],
  [/^Exit code (-?\d+)$/, 'Код выхода $1'],
  [/^A photo reaches only agents on this Mac, not on a server\.$/, 'Фото доходит только до агентов на этом Mac, не на сервере.'],
  [/^The photo didn't arrive whole\. Try again\.$/, 'Фото дошло не целиком. Попробуйте ещё раз.'],
  [/^Not a JPEG photo\.$/, 'Это не фото в JPEG.'],
  [/^No such project\.$/, 'Такого проекта нет.'],
  [/^This project has no workspace\.$/, 'В этом проекте нет рабочей области.'],
  [/^Starting agents from a phone is turned off in Kelp's Settings\.$/, 'Запуск агентов с телефона выключен в настройках Kelp.'],
  [/^No such task\.$/, 'Такой задачи нет.'],
  [/^An agent proposed this task: take it in Kelp's Tasks first\.$/, 'Эту задачу предложил агент: сначала примите её в задачах Kelp.'],
  [/^Couldn't read the tabs\.$/, 'Не удалось прочитать вкладки.'],
  [/^This is not a web address\.$/, 'Это не адрес сайта.'],
  [/^This address is too long\.$/, 'Этот адрес слишком длинный.'],
  [/^Kelp's Browser is turned off in Settings › Extensions\.$/, 'Браузер Kelp выключен: Настройки › Расширения.'],
  [/^Open Kelp on your Mac first\.$/, 'Сначала откройте Kelp на вашем Mac.'],
];

const ANSWERED = { Allowed: 'Разрешено', Denied: 'Запрещено' };
/** A conversation's lines that neither you nor the agent wrote. */
const NOTES = [
  // As the Mac's chat has it: what was allowed, without the question's own words round it.
  [/^(Allowed|Denied): Allow (?:(?:deleting|editing|writing|reading|fetching|searching the web for) )?(.+)\?$/s,
    (_, did, what) => `${ANSWERED[did]}: ${what}`],
  [/^(Allowed|Denied): /, (_, did) => `${ANSWERED[did]}: `],
  [/^Goal checked: not met yet\. /, 'Цель проверена: пока не достигнута. '],
  [/^Goal met$/, 'Цель достигнута'],
  [/^Finished in the background: /, 'Завершилось в фоне: '],
  [/^Failed in the background: /, 'Ошибка в фоне: '],
  [/^From the background: /, 'Из фона: '],
  [/^Another agent: /, 'Другой агент: '],
  [/^Conversation compacted$/, 'Разговор сжат'],
  [/^This turn goes on with (.+)$/s, 'Дальше отвечает $1'],
  [/^Recap: /, 'Сводка: '],
  [/^Request failed: /, 'Запрос не удался: '],
];

const ALLOWS = [
  [/^every edit$/, 'все правки'], [/^files in (.+)$/s, 'файлы в $1'], [/^every use of (.+)$/s, 'любое использование $1'],
  [/^pages on (.+)$/s, 'страницы на $1'], [/^(.+) commands$/s, 'команды $1'],
];

const LIMITS = { '5-hour': '5 часов', weekly: 'неделя', week: 'неделя', session: 'сессия', month: 'месяц', usage: '' };

/** `text` by the first of `lines` it is; null when it is none. */
const by = (lines, text) => {
  const line = lines.find(([english]) => english.test(text));
  return line ? text.replace(...line) : null;
};
export const sentence = text => by(SAID, text) ?? text;
export const note = text => by(NOTES, text) ?? text;
/** What This Session allows ("npm test commands and every edit"). With a part of another form all of it stays as it
    came, as on the Mac: a command has its own "and". */
export function allowance(words) {
  const parts = words.split(' and ').flatMap(part => (part.startsWith('files in ') ? [part] : part.split(', ')))
    .map(part => by(ALLOWS, part));
  return parts.includes(null) ? words : new Intl.ListFormat('ru').format(parts);
}
/** A limit by the agent's name for it ("5-hour"); a model's name before it ("Opus weekly") stays. '' for "usage", which
    says no more than that it is one. */
export const limit = kind => String(kind).replace(/[\w-]+$/, last => LIMITS[last] ?? last).trim();
