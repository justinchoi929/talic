import AppKit

struct DeletedClip {
    let row: Clip
    let body: ClipBody

    func restore(_ db: History, limits: Retention) throws -> ClipID {
        guard let item = PreparedClip(body, source: row.source, date: row.date) else {
            throw HistoryFailure(message: tr("error.restore"))
        }
        return try db.save(item, retention: limits, starred: row.starred, uses: row.uses)
    }
}

extension Browser {
    // 数据库操作会排队。关闭或重新唤起面板后，旧结果不能再改动界面或剪贴板。
    func runAction<T>(_ work: @escaping (History) throws -> T, then: @escaping (Browser, T) -> Void) {
        let ticket = session
        library.run({ db in Result { try work(db) } }) { [weak self] result in
            guard let self, self.session == ticket, self.panel.isVisible else { return }
            switch result {
            case .success(let value): then(self, value)
            case .failure(let error): self.showMessage(error.localizedDescription)
            }
        }
    }

    func use(_ ids: [ClipID], copyOnly: Bool, plain: Bool = false) {
        guard let id = ids.first else { return }
        let version = monitor.board.changeCount
        let separator = batch.separator.text
        runAction({ db -> ClipBody in
            if ids.count > 1 {
                let data = try db.joinedText(ids, separator: separator)
                return .text(String(decoding: data, as: UTF8.self))
            }
            guard let content = try db.body(id) else { throw HistoryFailure(message: tr("error.missingClip")) }
            if !plain, case .files(let paths) = content, paths.contains(where: { !FileManager.default.fileExists(atPath: $0) }) {
                throw HistoryFailure(message: tr("error.missingFile"))
            }
            return content
        }) { browser, body in
            guard browser.monitor.board.changeCount == version else {
                browser.showMessage(tr("error.changed"))
                return
            }
            browser.deliver(body, ids: ids, paste: !copyOnly, plain: plain || ids.count > 1)
        }
    }

    private func deliver(_ body: ClipBody, ids: [ClipID], paste: Bool, plain: Bool) {
        // 单击和回车始终先复制完整内容。即使没有粘贴权限，也可以再次按 ⌘V。
        guard monitor.put(body, plain: plain) else { showMessage(tr("error.write")); return }
        library.run { try $0.recordUse(ids) }
        let recipient = target
        dismiss()
        guard paste, let recipient else { return }
        let ticket = session
        PasteTarget.paste(into: recipient, board: monitor.board) { [weak self] in
            self?.session == ticket
        }
    }

    func star() {
        guard batch.isEmpty, canActOnRow, let item = list.current else { return }
        let index = list.selectedIndex
        let retention = prefs.retention
        runAction({ db in
            try db.setStarred(item.id, !item.starred)
            if item.starred { try db.prune(retention) }
        }) { browser, _ in
            browser.reload(keeping: item.id, fallback: index)
        }
    }

    func remove() {
        guard batch.isEmpty, canActOnRow, let item = list.current else { return }
        let index = list.selectedIndex
        runAction({ db -> DeletedClip? in
            guard let body = try db.body(item.id) else { return nil }
            try db.delete(item.id)
            return DeletedClip(row: item, body: body)
        }) { browser, value in
            browser.deleted = value
            browser.showMessage(tr("panel.deleted"), duration: 6, undo: value != nil)
            browser.reload(fallback: index)
        }
    }

    func undoRemove() {
        guard let deleted else { return }
        self.deleted = nil
        let retention = prefs.retention
        runAction({ try deleted.restore($0, limits: retention) }) { browser, id in
            browser.showMessage(tr("panel.restored"))
            browser.reload(keeping: id)
        }
    }

    func actions() -> NSMenu? {
        guard let item = list.current, canActOnRow else { return nil }
        let ticket = session
        let menu = NSMenu()
        // 弹出菜单后内容可能发生变化，旧菜单不能操作新选中项。
        func command(_ title: String, _ icon: String, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command,
                     _ action: @escaping (Browser) -> Void) {
            menu.command(title, icon: icon, key: key, modifiers: modifiers) { [weak self] in
                guard let self, self.session == ticket,
                      self.canActOnRow, self.list.selection == item.id else { return }
                action(self)
            }
        }
        if !batch.isEmpty {
            if item.kind.hasText && !view.zoomed {
                let picked = batch.ids.contains(item.id)
                command(tr(picked ? "batch.remove" : "batch.add"), picked ? "minus.circle" : "plus.circle", "") {
                    $0.toggleBatch(item)
                }
            }
            command(tr("action.cancel"), "xmark", "") { $0.cancelBatch() }
            return menu
        }
        let paste = canPaste
        if paste {
            let title = target?.localizedName.map { tr("action.pasteTo", $0) } ?? tr("action.pasteGeneric")
            command(title, "clipboard", "\r", []) { $0.useSelection() }
        }
        if item.kind != .image {
            let title = item.kind == .file
                ? tr(paste ? "action.pastePath" : "action.copyPath")
                : tr(paste ? "action.pasteText" : "action.copyText")
            command(title, "textformat", "\r", .shift) {
                $0.useSelection(copyOnly: !paste, plain: true)
            }
        }
        command(tr("action.copyOnly"), "doc.on.doc", "c") { $0.useSelection(copyOnly: true) }
        if item.kind.hasText && !view.zoomed {
            command(tr("batch.start"), "checklist", "") { $0.toggleBatch(item) }
        }
        if item.kind == .image {
            menu.divider()
            command(tr("shot.edit"), "pencil", "") { $0.openImage(item.id, action: .markup) }
            command(tr("shot.readAction"), "text.viewfinder", "") { $0.openImage(item.id, action: .read) }
            command(tr("image.translate"), "character.bubble", "") { $0.openImage(item.id, action: .translate) }
            command(tr("shot.pinAction"), "pin", "") { $0.openImage(item.id, action: .pin) }
            command(tr("shot.saveAction"), "square.and.arrow.down", "") { $0.openImage(item.id, action: .save) }
        } else if item.kind.hasText {
            command(tr("shot.translateAction"), "character.bubble", "") { browser in
                browser.runAction({ try $0.body(item.id) }) { panel, body in
                    guard case .text(let value, _, _) = body else { return }
                    panel.dismiss()
                    panel.onTranslate?(value)
                }
            }
        }
        menu.divider()
        command(item.starred ? tr("action.unfavorite") : tr("action.favorite"), item.starred ? "star.slash" : "star", "s") { $0.star() }
        command(view.zoomed ? tr("action.back") : tr("action.preview"), "eye", "y") { $0.toggleZoom() }
        menu.divider()
        command(tr("action.delete"), "trash", "\u{8}") { $0.remove() }
        return menu
    }

    private func openImage(_ id: ClipID, action: ImageAction) {
        runAction({ try $0.body(id) }) { browser, body in
            guard case .image(let bytes, _) = body else { return }
            browser.dismiss()
            browser.onImageAction?(bytes, action)
        }
    }

    func filterMenu() -> NSMenu {
        let menu = NSMenu()
        menu.command(tr("panel.all"), checked: filter.kind == nil) { [weak self] in
            self?.filter.kind = nil
            self?.reload()
        }
        for kind in ClipKind.allCases {
            menu.command(kind.name, icon: kind.icon, checked: filter.kind == kind) { [weak self] in
                self?.filter.kind = kind
                self?.reload()
            }
        }
        return menu
    }
}
