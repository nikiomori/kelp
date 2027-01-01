import Foundation

/// The words sites have on their buttons that macOS, which doesn't see the button, takes for others: Close is "near" to
/// it, and Home a house. Limit: mostly from English, into the languages Kelp speaks.
enum PageLabels {
    private static let languages = ["ru", "de", "es", "ja", "zh"]
    private static let table = """
        about | О сайте | Über uns | Acerca de | 概要 | 关于
        ask | Спросить | Fragen | Preguntar | 質問する | 提问
        by | Автор: | Von | Por | 作成者： | 作者：
        careers, jobs | Вакансии | Karriere | Empleo | 採用情報 | 招聘
        clear | Очистить | Löschen | Borrar | クリア | 清除
        close | Закрыть | Schließen | Cerrar | 閉じる | 关闭
        contact | Контакты | Kontakt | Contacto | お問い合わせ | 联系我们
        copy | Копировать | Kopieren | Copiar | コピー | 复制
        docs | Документация | Dokumentation | Documentación | ドキュメント | 文档
        explore | Обзор | Entdecken | Explorar | 見つける | 探索
        faq | Вопросы и ответы | FAQ | Preguntas frecuentes | よくある質問 | 常见问题
        features | Возможности | Funktionen | Funciones | 機能 | 功能
        follow | Подписаться | Folgen | Seguir | フォローする | 关注
        following | Подписки | Folge ich | Siguiendo | フォロー中 | 正在关注
        fork | Форк | Fork | Fork | フォーク | 复刻
        forks | Форки | Forks | Forks | フォーク | 复刻
        hide | Скрыть | Ausblenden | Ocultar | 隠す | 隐藏
        home | Главная | Startseite | Inicio | ホーム | 首页
        hot, popular | Популярное | Beliebt | Popular | 人気 | 热门
        latest | Последнее | Neueste | Lo último | 最新 | 最新
        legal | Правовая информация | Rechtliches | Aviso legal | 法的情報 | 法律信息
        like | Нравится | Gefällt mir | Me gusta | いいね | 赞
        live | В эфире | Live | En directo | ライブ | 直播
        log in, login, sign in | Войти | Anmelden | Iniciar sesión | ログイン | 登录
        log out, logout, sign out | Выйти | Abmelden | Cerrar sesión | ログアウト | 退出登录
        more | Ещё | Mehr | Más | もっと見る | 更多
        new | Новое | Neu | Nuevo | 新着 | 最新
        newest | Сначала новые | Neueste zuerst | Más recientes | 新しい順 | 最新优先
        ok | ОК | OK | Aceptar | OK | 好
        oldest | Сначала старые | Älteste zuerst | Más antiguos | 古い順 | 最早优先
        play | Воспроизвести | Abspielen | Reproducir | 再生 | 播放
        post | Опубликовать | Posten | Publicar | 投稿する | 发布
        previous | Назад | Zurück | Anterior | 前へ | 上一页
        pricing | Цены | Preise | Precios | 料金 | 价格
        pull requests | Пул-реквесты | Pull Requests | Pull requests | プルリクエスト | 拉取请求
        retry | Повторить | Erneut versuchen | Reintentar | 再試行 | 重试
        select | Выбрать | Auswählen | Seleccionar | 選択 | 选择
        talk | Обсуждение | Diskussion | Discusión | ノート | 讨论
        view | Посмотреть | Ansehen | Ver | 表示 | 查看
        views | Просмотры | Aufrufe | Visualizaciones | 表示回数 | 浏览量
        """
    private static let labels: [String: [String]] = table.split(separator: "\n").reduce(into: [:]) { all, row in
        let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        for word in cells[0].components(separatedBy: ", ") { all[word] = Array(cells.dropFirst()) }
    }

    /// Into English only these few come out wrong.
    private static let english = [
        "все": "All", "главная": "Home", "ответить": "Reply", "odpowiedz": "Reply", "dalej": "Next",
        "strona główna": "Home"
    ]

    /// A button's words in the other language, in small letters or capitals as they are on the page.
    static func label(_ words: String, _ from: String, _ to: String) -> String? {
        let language = Locale.Language(identifier: to)
        if PageTranslation.base(to) == "en", let all = english[words.lowercased()] {
            return words == words.lowercased() ? all.lowercased() : all
        }
        guard PageTranslation.base(from) == "en", language.script != .hanTraditional,
            let place = languages.firstIndex(of: PageTranslation.base(to)), let all = labels[words.lowercased()]
        else { return nil }
        if words.count > 2, words == words.uppercased() { return all[place].uppercased() }
        return words == words.lowercased() && languages[place] != "de" ? all[place].lowercased() : all[place]
    }
}
