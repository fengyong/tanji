import XCTest

/// 原生 UI 回归：覆盖「只能靠点按验证」的几条路径。
///
/// 自动化跑不了真机手势，这一组负责守住主干：
/// 启动 → 五个 Tab 可切换 → 订单详情能打开 → 设置页能导出备份。
///
/// 定位方式：能用 `accessibilityIdentifier` 就用标识（订单行 `order.row.<id>`、
/// 导出按钮 `export.json`）；只有标识缺失时才退回文案匹配，
/// 且一律用 CONTAINS（这些按钮的可访问性标签是「标题 + 副标题」的拼接串）。
final class TanjiNativeUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // 每次启动先重置成 Demo 种子：测试会推进订单状态、打卡，
        // 不重置的话后一个用例的起点会被前一个改掉。
        app.launchArguments = ["-tanji-reset"]
        app.launch()
    }

    private func tabBarButton(_ name: String) -> XCUIElement {
        app.tabBars.buttons[name]
    }

    /// 按文案包含关系找按钮（.plain 按钮的标签是子元素拼接，不能用等值匹配）。
    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// 从设置页新建一个账号。Demo 种子没有账号：归属入口、新建表单的账号选择都依赖它。
    /// 设置页入口在「统计」Tab：不在那一页、或设置页还没开，就先打开；设置页已经开着就直接加。
    /// 返回时设置页还开着。
    private func addAccount(named name: String) {
        if !app.buttons["account.add"].firstMatch.exists {
            tabBarButton("统计").tap()
            let gear = app.buttons["打开设置"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 6))
            gear.tap()
        }
        let add = app.buttons["account.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let nameField = app.textFields["account.field.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 6))
        nameField.tap()
        nameField.typeText(name + "\n")
        app.buttons["account.save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["account.save"].firstMatch.waitForNonExistence(timeout: 8), "账号保存后表单应关闭")
    }

    /// 滚到元素可点为止：只用系统滑动，不用坐标拖拽（弹层里拖拽会触发下滑关闭，卡住测试）。
    private func scrollTo(_ element: XCUIElement, upward: Bool = true) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "元素应存在：\(element)")
        for _ in 0..<8 {
            if element.isHittable { return }
            if upward { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(element.isHittable)
    }

    /// 点到「当前这一层」里可点的那个按钮：详情页和它上面的表单都可能有同名的收款按钮，
    /// 被弹层盖住的那个点不到，只有点得动的才是当前层。
    private func tapHittable(_ text: String, upward: Bool = true) {
        let query = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text))
        for _ in 0..<8 {
            if let hit = query.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                hit.tap()
                return
            }
            if upward { app.swipeUp() } else { app.swipeDown() }
        }
        XCTFail("找不到可点的「\(text)」")
    }

    /// 新建保存后 App 会在半秒后跳到行程页。等它跳完再点别的标签，
    /// 否则刚切走又会被它切回行程页。月历右上角的「下个月」是行程页独有的。
    private func waitForTripJump() {
        XCTAssertTrue(app.buttons["下个月"].firstMatch.waitForExistence(timeout: 6), "新建保存后应跳到行程页")
    }

    /// 撤销尾款后改备注保存，再重启：已撤销的收款不能被表单里的旧快照写回来。
    func testRevokedReceiptStaysRevokedAfterEditingFromDetail() {
        revokeFinalThenEditNoteAndVerify(fromTrip: false)
    }

    /// 同一条路径从行程页进表单：两处入口共用一份保存逻辑，都要守住。
    func testRevokedReceiptStaysRevokedAfterEditingFromTrip() {
        revokeFinalThenEditNoteAndVerify(fromTrip: true)
    }

    private func revokeFinalThenEditNoteAndVerify(fromTrip: Bool) {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        XCTAssertTrue(tabBarButton("行程").waitForExistence(timeout: 12))
        if fromTrip {
            tabBarButton("行程").tap()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let appointment = calendar.date(byAdding: .day, value: -6, to: Date())!
            if calendar.component(.month, from: appointment) != calendar.component(.month, from: Date()) {
                app.buttons["上个月"].tap()
            }
            let day = calendar.component(.day, from: appointment)
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(day) 日，")).firstMatch.tap()
            let edit = app.buttons["编辑 老门东火锅·旗舰店"].firstMatch
            scrollTo(edit)
            edit.tap()
        } else {
            openSettledDemoOrder()
            app.buttons["编辑订单"].tap()
        }
        tapHittable("撤销尾款记录")
        app.buttons["撤销记录"].tap()
        XCTAssertTrue(button(containing: "补记尾款已收").waitForExistence(timeout: 6))
        let note = app.textFields["order.field.note"]
        scrollTo(note, upward: false)
        note.tap()
        note.typeText(" 撤销后修改")
        let save = app.buttons["order.save"]
        scrollTo(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6))

        app.terminate()
        app.launchArguments = ["-tanji-privacy-visible"]
        app.launch()
        openSettledDemoOrder()
        let collect = button(containing: "收尾款")
        scrollTo(collect)
        XCTAssertTrue(collect.label.contains("¥1,100"), "实际：\(collect.label)")
        XCTAssertFalse(app.staticTexts["已结清"].exists)
    }

    /// 尾款只收了一部分（没收齐）时也要能撤销：撤销入口不能只在「整期收齐」后出现。
    func testPartialReceiptCanBeRevokedFromDetail() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        openSettledDemoOrder()

        tapHittable("撤销尾款记录")
        app.buttons["撤销"].tap()
        XCTAssertTrue(button(containing: "补记尾款已收").waitForExistence(timeout: 6))
        let restored = button(containing: "收尾款")
        scrollTo(restored)
        XCTAssertTrue(restored.label.contains("¥1,100"), "撤销后应重新欠满 1,100：\(restored.label)")

        restored.tap()
        let amount = app.textFields["payment.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        amount.tap()
        // 表单会把待收额预填进金额框，三击全选后再输入才是「只收一部分」。
        amount.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        amount.typeText("500")
        XCTAssertEqual(amount.value as? String, "500", "金额框应只剩手输的 500")
        let save = app.buttons["payment.save"]
        scrollTo(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6), "收款表单应关掉")

        let revoke = button(containing: "撤销尾款记录")
        scrollTo(revoke)
        XCTAssertTrue(revoke.exists, "只收了一部分也要能撤销")
        XCTAssertFalse(app.staticTexts["已结清"].exists, "没收齐不该显示已结清")
        revoke.tap()
        app.buttons["撤销"].tap()
        XCTAssertTrue(button(containing: "补记尾款已收").waitForExistence(timeout: 6))
        let backToFull = button(containing: "收尾款")
        scrollTo(backToFull)
        XCTAssertTrue(backToFull.label.contains("¥1,100"), "撤销部分收款后待收要回到 1,100：\(backToFull.label)")
    }

    /// 详情页「送审结果」点到的是当前结果时要清掉（与 Web 版一致），不必进编辑表单才能取消。
    func testReviewResultCanBeClearedByTappingAgain() {
        openSettledDemoOrder()
        // 按整串找：包含匹配会先命中「不合格」。
        let pass = app.buttons["合格"].firstMatch
        scrollTo(pass)
        pass.tap()
        let marked = app.buttons["✓ 合格"].firstMatch
        XCTAssertTrue(marked.waitForExistence(timeout: 4), "点「合格」应标记为合格")
        marked.tap()
        XCTAssertTrue(app.staticTexts["已清除送审结果"].waitForExistence(timeout: 4), "再点一次应清除送审结果")
        XCTAssertTrue(pass.waitForExistence(timeout: 4), "清除后应回到未标记")
    }

    /// 行程分享是一张图片：点分享先出预览图，底下是「分享 / 保存图片」。
    func testTripShareShowsImagePreview() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        app.buttons["分享行程"].firstMatch.tap()
        let preview = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", "share.preview.image")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 6), "应弹出行程分享预览图")
        let confirm = app.buttons["share.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4), "预览底下应有「分享 / 保存图片」")
        app.buttons["关闭"].firstMatch.tap()
    }

    /// 详情页的收款按钮不再一颗占一整行：定金、尾款并排各占一半，和下面「补记 / 撤销」一行对齐；
    /// 只剩一颗时占左半边，不撑回整行。
    func testDetailCollectButtonsShareOneRowAndStayCompact() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        XCTAssertTrue(tabBarButton("订单").waitForExistence(timeout: 12))
        tabBarButton("订单").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("云端西餐厅\n")
        let row = app.buttons["order.row.7"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()

        let deposit = button(containing: "收定金")
        let final = button(containing: "收尾款")
        scrollTo(final)
        XCTAssertTrue(deposit.exists, "待定金的单应同时有「收定金」")
        XCTAssertEqual(deposit.frame.midY, final.frame.midY, accuracy: 1, "两颗收款按钮应在同一行")
        XCTAssertLessThanOrEqual(deposit.frame.maxX, final.frame.minX, "定金在左、尾款在右")
        XCTAssertEqual(deposit.frame.width, final.frame.width, accuracy: 1, "两颗等宽")
        let half = final.frame.width
        XCTAssertGreaterThan(half, app.frame.width * 0.3)
        XCTAssertLessThan(half, app.frame.width * 0.6, "收款按钮只占半行，不应是整行大按钮")
        XCTAssertLessThanOrEqual(final.frame.height, 46)
        let leftEdge = deposit.frame.minX

        tapHittable("补记定金已收")
        XCTAssertTrue(button(containing: "撤销定金记录").waitForExistence(timeout: 6))
        let lone = button(containing: "收尾款")
        scrollTo(lone)
        XCTAssertFalse(button(containing: "收定金").exists, "定金已收后不应再有「收定金」")
        XCTAssertEqual(lone.frame.width, half, accuracy: 1, "只剩尾款时仍占半行")
        XCTAssertEqual(lone.frame.minX, leftEdge, accuracy: 1, "只剩一颗时占左半边")
    }

    /// 收款表单记完一笔，提示条带「撤销」：点一下只回滚刚记的这一笔（与 Web 版一致）。
    func testPaymentToastUndoRollsBackTheJustRecordedReceipt() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        openSettledDemoOrder()
        tapHittable("撤销尾款记录")
        app.buttons["撤销"].tap()
        let collect = button(containing: "收尾款")
        XCTAssertTrue(collect.waitForExistence(timeout: 6))
        scrollTo(collect)
        collect.tap()
        let amount = app.textFields["payment.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        let save = app.buttons["payment.save"]
        scrollTo(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 6), "收款表单应关掉")

        let undo = app.buttons["toast.action"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 4), "收款后的提示条应带「撤销」")
        XCTAssertEqual(undo.label, "撤销这笔收款")
        // 提示条能点，但不能把整页都拦住。
        XCTAssertTrue(app.buttons["关闭"].firstMatch.isHittable, "提示条带按钮时页面其余部分仍应可点")
        undo.tap()
        XCTAssertTrue(app.staticTexts["已撤销该笔收款"].waitForExistence(timeout: 4))
        let restored = button(containing: "收尾款")
        XCTAssertTrue(restored.waitForExistence(timeout: 6), "撤销后应重新出现「收尾款」")
        XCTAssertTrue(restored.label.contains("¥1,100"), "实际：\(restored.label)")
        XCTAssertFalse(app.staticTexts["已结清"].exists)
    }

    /// 详情页「补记…已收」的提示条同样带「撤销」。
    func testMarkPaidToastUndoRollsBackTheMarkedReceipt() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        openSettledDemoOrder()
        tapHittable("撤销尾款记录")
        app.buttons["撤销"].tap()
        XCTAssertTrue(button(containing: "补记尾款已收").waitForExistence(timeout: 6))

        tapHittable("补记尾款已收")
        let undo = app.buttons["toast.action"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 4), "补记后的提示条应带「撤销」")
        undo.tap()
        XCTAssertTrue(app.staticTexts["已撤销该笔收款"].waitForExistence(timeout: 4))
        XCTAssertTrue(button(containing: "补记尾款已收").waitForExistence(timeout: 6), "撤销后应回到可补记")
        XCTAssertFalse(app.staticTexts["已结清"].exists)
    }

    /// 详情页右上角「复制订单」：立刻多出一笔新单并打开它的编辑表单；副本不带原单的进度和收款。
    func testDuplicateOrderFromDetailCreatesACopyAndOpensItForEditing() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        openSettledDemoOrder()
        app.buttons["order.duplicate"].firstMatch.tap()
        let toast = app.staticTexts["已复制订单，正在编辑副本"]
        XCTAssertTrue(toast.waitForExistence(timeout: 4), "复制后应提示正在编辑副本")
        let store = app.textFields["order.field.store"]
        XCTAssertTrue(store.waitForExistence(timeout: 6), "复制后应打开副本的编辑表单")
        XCTAssertEqual(store.value as? String, "老门东火锅·旗舰店", "副本应带上原单的商家")

        // 什么都不改直接保存：副本和原单同一时段，表单只提示冲突、不拦截。
        let save = app.buttons["order.save"]
        scrollTo(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8), "保存后编辑表单应关闭")

        // 详情页已切到副本：编号变了，定金和尾款都还能收。
        let title = app.navigationBars.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "订单 #")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertNotEqual(title.label, "订单 #14", "详情页应切到副本，实际：\(title.label)")
        let deposit = button(containing: "收定金")
        let final = button(containing: "收尾款")
        XCTAssertTrue(deposit.label.contains("¥500"), "副本应重新欠定金 500，实际：\(deposit.label)")
        XCTAssertTrue(final.label.contains("¥1,100"), "副本应重新欠尾款 1,100，实际：\(final.label)")

        // 原单还在：列表里这家店变成两笔。
        app.buttons["关闭"].firstMatch.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "order.row.", "老门东火锅"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(rows.count, 2, "复制后同一商家应有两笔")
    }

    /// 地点有值时详情页才出现「导航」；没填地点就没有。（不真点：点了会离开 App 去开地图。）
    func testNavigateButtonOnlyShowsWhenTheOrderHasALocation() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        XCTAssertTrue(tabBarButton("订单").waitForExistence(timeout: 12))
        tabBarButton("订单").tap()
        app.buttons["order.row.7"].firstMatch.tap()
        let navigate = app.buttons["order.navigate"].firstMatch
        let section = app.staticTexts["预约与店铺"].firstMatch
        // 「预约与店铺」在页面靠下，网格里屏幕外的格子不会实例化：先滚到那一块再断言。
        scrollTo(section)
        XCTAssertFalse(navigate.exists, "没填地点不应出现「导航」")

        // 填上地点再看。
        app.buttons["编辑订单"].tap()
        let location = app.textFields["order.field.location"]
        scrollTo(location)
        location.tap()
        location.typeText("中山路 1 号")
        let save = app.buttons["order.save"]
        scrollTo(save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8), "保存后编辑表单应关闭")
        scrollTo(section)
        app.swipeUp()
        XCTAssertTrue(navigate.waitForExistence(timeout: 6), "填了地点应出现「导航」")
    }

    /// 收款页「最近收款」旁的「导出流水 ›」：点了导出 CSV，提示存到了「文件 › 探记」。
    func testPayTabExportsFlowsFromRecentSection() {
        XCTAssertTrue(tabBarButton("收款").waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        let export = app.buttons["pay.export"].firstMatch
        scrollTo(export)
        export.tap()
        XCTAssertTrue(app.staticTexts["已保存到「文件 › 探记」"].waitForExistence(timeout: 4), "应提示导出成功")
    }

    /// 收款页「最近收款」只给最近 8 笔，卡片底部必须有进入全部流水的入口。
    func testPayTabOpensFullPaymentLedger() {
        XCTAssertTrue(tabBarButton("收款").waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        let ledger = app.buttons["pay.ledger"].firstMatch
        scrollTo(ledger)
        ledger.tap()
        XCTAssertTrue(app.staticTexts["全部流水"].waitForExistence(timeout: 6), "应打开全部流水弹层")
        XCTAssertFalse(app.buttons["pay.export"].isHittable, "流水弹层应盖住收款页")
    }

    /// 行程页左右滑切日：左滑去后一天，右滑回今天。在月历上滑，避开「未来 7 天」横条。
    func testTripPageSwipesBetweenDays() {
        XCTAssertTrue(tabBarButton("行程").waitForExistence(timeout: 12))
        tabBarButton("行程").tap()
        let today = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "今日行程")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 6), "刚进行程页选中今天")
        // 往下滚一点，让月历落到屏幕上部三分之一。
        app.swipeUp()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let prefix = "\(calendar.component(.month, from: tomorrow))月\(calendar.component(.day, from: tomorrow))日 · 周"
        let tomorrowTitle = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch

        // 快滑：慢吞吞的拖动不算切日（0.8 秒内滑完才算）。
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.3)),
                   withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(tomorrowTitle.waitForExistence(timeout: 4), "左滑后应切到明天")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3)),
                   withVelocity: .fast, thenHoldForDuration: 0.1)
        XCTAssertTrue(today.waitForExistence(timeout: 4), "右滑后应回到今天")
    }

    private func openSettledDemoOrder() {        XCTAssertTrue(tabBarButton("订单").waitForExistence(timeout: 12))
        tabBarButton("订单").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("老门东火锅\n")
        let row = app.buttons["order.row.14"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
    }

    func testLaunchShowsHome() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8), "首页应显示「今日安排」")
        // 首屏卡片有三种形态（下一站 / 今天的店都拍完了 / 今天没有安排），
        // 取决于当天的数据状态，这里只断言首屏卡片确实出现了。
        let kickers = ["下一站", "Next stop / 下一站", "Today / 今日完成", "A clear day / 空白档期"]
        let hasCard = kickers.contains { app.staticTexts[$0].exists }
        XCTAssertTrue(hasCard, "首页应显示首屏安排卡片")
    }

    func testSwitchesAcrossTabs() {
        XCTAssertTrue(tabBarButton("行程").waitForExistence(timeout: 8))
        tabBarButton("行程").tap()
        XCTAssertTrue(app.staticTexts["行程"].waitForExistence(timeout: 5), "切到行程页")

        tabBarButton("订单").tap()
        XCTAssertTrue(app.staticTexts["订单"].waitForExistence(timeout: 5), "切到订单页")

        tabBarButton("收款").tap()
        XCTAssertTrue(app.staticTexts["收款"].waitForExistence(timeout: 5), "切到收款页")

        tabBarButton("统计").tap()
        XCTAssertTrue(app.staticTexts["统计"].waitForExistence(timeout: 5), "切到统计页")
        XCTAssertTrue(app.staticTexts["每日实收"].waitForExistence(timeout: 5), "统计页应有「每日实收」图表")
    }

    /// 首页的跨标签跳转必须**直接切过去**，不能只弹「请在底部切到…」的提示。
    func testHomeJumpsAcrossTabs() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8), "应在首页")

        // 「今日拍摄」分区标题右侧的「整月行程 ›」
        let tripLink = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "整月行程")
        ).firstMatch
        XCTAssertTrue(tripLink.waitForExistence(timeout: 6), "首页应有「整月行程 ›」入口")
        tripLink.tap()

        XCTAssertTrue(app.staticTexts["行程"].waitForExistence(timeout: 6), "点「整月行程 ›」应直接切到行程页")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "请在底部")).firstMatch.exists,
            "跨标签跳转不应再弹「请在底部切到…」的提示"
        )

        // 切回首页，验证「统计 ›」
        tabBarButton("首页").tap()
        let statsLink = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "统计 ›")
        ).firstMatch
        XCTAssertTrue(statsLink.waitForExistence(timeout: 6), "首页应有「统计 ›」入口")
        statsLink.tap()
        XCTAssertTrue(app.staticTexts["统计"].waitForExistence(timeout: 6), "点「统计 ›」应直接切到统计页")
    }

    func testOpensOrderDetail() {
        tabBarButton("订单").tap()
        // 用标识找订单行：靠「第一个按钮」会误命中顶栏的隐私开关。
        let firstRow = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "order.row.")
        ).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8), "订单页应有订单行")
        firstRow.tap()

        // 详情弹层里必须有可执行的动作，才算打开成功。
        // 详情页的行内动作随工作线状态变化，这里只要出现任一推进按钮即可。
        let candidates = ["标记已拍摄", "已选完，标记提审", "标记发副片", "标记发正片", "标记已发布"]
        let opened = candidates.contains { button(containing: $0).waitForExistence(timeout: 3) }
        XCTAssertTrue(opened, "订单详情应打开并给出推进动作按钮")
    }

    func testPrivacyModeDoesNotLeakAmountsIntoPaymentFormOrChart() {
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-hidden"]
        app.launch()

        tabBarButton("收款").tap()
        let collect = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "pay.collect.")
        ).firstMatch
        XCTAssertTrue(collect.waitForExistence(timeout: 8), "演示数据应有待收款订单")
        collect.tap()

        let amount = app.textFields["payment.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 6))
        XCTAssertFalse(amount.isEnabled)
        let amountValue = (amount.value as? String) ?? ""
        XCTAssertTrue(["", "¥✱✱✱"].contains(amountValue), "隐藏时输入框不能绑定真实待收金额")
        XCTAssertTrue(app.staticTexts["¥✱✱✱"].waitForExistence(timeout: 3), "收款弹层金额必须打码")
        XCTAssertFalse(button(containing: "确认收款").isEnabled)

        app.buttons["取消"].firstMatch.tap()
        tabBarButton("统计").tap()
        let masked = app.staticTexts.matching(NSPredicate(format: "label == %@", "¥✱✱✱")).firstMatch
        XCTAssertTrue(masked.waitForExistence(timeout: 6), "统计图及摘要金额必须打码")
    }

    /// 金额隐藏时收款弹层不是死路：有说明、有「验证」入口；金额可见时没有这块说明。
    func testPaymentFormExplainsWhenAmountsAreHidden() {
        // 隐藏状态跨启动保留：上一轮的隐私用例会留下「已隐藏」。先明确设成可见。
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-visible"]
        app.launch()
        // 金额可见：直接能收。
        XCTAssertTrue(app.tabBars.buttons["收款"].waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        let collect = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "pay.collect.")
        ).firstMatch
        XCTAssertTrue(collect.waitForExistence(timeout: 8), "演示数据应有待收款订单")
        collect.tap()
        XCTAssertTrue(app.textFields["payment.amount"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.otherElements["payment.privacyNotice"].firstMatch.exists,
                       "金额可见时不应出现隐私说明")
        XCTAssertTrue(button(containing: "确认收款").isEnabled, "金额可见时确认收款应可点")
        app.buttons["取消"].firstMatch.tap()

        // 金额隐藏：讲清原因，并给出验证入口。
        app.terminate()
        app.launchArguments = ["-tanji-reset", "-tanji-privacy-hidden"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["收款"].waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        XCTAssertTrue(collect.waitForExistence(timeout: 8))
        collect.tap()
        XCTAssertTrue(app.textFields["payment.amount"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["验证并显示金额"].waitForExistence(timeout: 4),
                      "金额隐藏时应有「验证并显示金额」")
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "金额已隐藏")).firstMatch.exists,
            "应说明为什么不能收款")
        XCTAssertFalse(button(containing: "确认收款").isEnabled, "隐藏时确认收款仍应置灰")
    }

    func testSettingsExportsBackup() {
        tabBarButton("统计").tap()
        let gear = app.buttons["打开设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 6), "统计页应有设置入口")
        gear.tap()
        XCTAssertTrue(app.staticTexts["设置"].waitForExistence(timeout: 6), "应进入设置页")

        let export = app.buttons["export.json"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 6), "设置页应有「保存 JSON 备份」")
        export.tap()

        // 导出后要能看到「已保存到「文件 › 探记」」的提示。
        // 提示条挂在设置页这一层的宿主上（sheet 会盖住根层的提示条）。
        let saved = app.staticTexts["已保存到「文件 › 探记」"]
        XCTAssertTrue(saved.waitForExistence(timeout: 8), "导出后应提示文件落在「探记」文件夹")
    }

    /// 账号归属是逐单勾选的多选：能看到是哪些单、能全不选、按钮写明改挂几笔。
    func testAssignAccountListsOrdersWithCheckboxes() {
        // 冷启动时标签栏要晚一点才出现：先等，再点。
        XCTAssertTrue(tabBarButton("统计").waitForExistence(timeout: 12), "应出现底部标签栏")
        tabBarButton("统计").tap()
        let gear = app.buttons["打开设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 6))
        gear.tap()

        // Demo 种子没有账号：先建一个，归属入口才会出现。
        let add = app.buttons["account.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), "设置页应有「添加」账号入口")
        add.tap()
        let nameField = app.textFields["account.field.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 6))
        nameField.tap()
        nameField.typeText("TestAcct\n")
        app.buttons["account.save"].firstMatch.tap()

        let entry = button(containing: "批量改挂")
        XCTAssertTrue(entry.waitForExistence(timeout: 8), "有未指定账号的订单时应出现「批量改挂」入口")
        entry.tap()

        let action = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "改挂选中的")
        ).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 6), "应出现「改挂选中的 N 笔」按钮")
        XCTAssertTrue(action.isEnabled, "默认全选，按钮应可点")
        let checked = app.buttons.matching(NSPredicate(format: "value == %@", "已选中"))
        XCTAssertGreaterThan(checked.count, 0, "订单行应逐条带勾选状态")

        button(containing: "全不选").tap()
        XCTAssertFalse(action.isEnabled, "全不选后按钮应置灰")

        button(containing: "全选").tap()
        XCTAssertTrue(action.isEnabled, "全选后按钮恢复可点")
        action.tap()

        XCTAssertTrue(app.staticTexts["设置"].waitForExistence(timeout: 8), "全部挂完后应回到设置页")
        sleep(1)
        XCTAssertFalse(entry.exists, "没有未指定订单后入口应消失")
    }

    /// 表单填了内容后，关闭要先确认，不能一点就丢；没填内容时直接关。
    func testOrderFormAsksBeforeDiscardingChanges() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        // 订单表单换成系统导航栏后，关闭按钮是左上角的「取消」。
        let close = app.buttons["取消"].firstMatch

        // 什么都没填：直接关闭，不弹确认。
        app.buttons["新建预约"].firstMatch.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        close.tap()
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 6), "没填内容时应直接关闭")
        XCTAssertFalse(app.buttons["放弃修改"].exists)

        // 填了内容：先确认。
        app.buttons["新建预约"].firstMatch.tap()
        let store = app.textFields["order.field.store"]
        XCTAssertTrue(store.waitForExistence(timeout: 6), "新建表单应有「品名 / 商家」输入框")
        store.tap()
        store.typeText("测试商家")
        close.tap()
        // 系统弹窗里的按钮在这个 Xcode 下不一定暴露成 Button，按任意类型 + 文案找。
        let discard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "放弃修改")).firstMatch
        let keepEditing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "继续编辑")).firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4), "有未保存的修改时应先确认")
        XCTAssertTrue(keepEditing.waitForExistence(timeout: 4), "弹窗应有「继续编辑」")
        keepEditing.tap()
        XCTAssertTrue(store.waitForExistence(timeout: 4), "选「继续编辑」应留在表单")
        XCTAssertEqual(store.value as? String, "测试商家", "选「继续编辑」后已填内容要还在")
        close.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 6), "放弃后应回到首页")
    }

    /// 行程页选中哪一天，点「+」新建的预约就默认落在那天（原来固定是今天）。
    func testNewOrderFromTripUsesSelectedDay() {
        XCTAssertTrue(tabBarButton("行程").waitForExistence(timeout: 12))
        tabBarButton("行程").tap()

        // 选「明天」；明天跨月时先翻到下个月。
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        if calendar.component(.month, from: tomorrow) != calendar.component(.month, from: today) {
            let next = app.buttons["下个月"].firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 6))
            next.tap()
        }
        let day = calendar.component(.day, from: tomorrow)
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(day) 日，")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 6), "月历里应有明天那一格")
        cell.tap()

        app.buttons["新建预约"].firstMatch.tap()
        let picker = app.buttons["日期选择器"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 6), "新建表单应有日期选择器")
        let value = (picker.value as? String) ?? ""
        let expected = "\(calendar.component(.month, from: tomorrow))月\(day)日"
        XCTAssertTrue(value.contains(expected), "表单日期应是选中的那天（\(expected)），实际：\(value)")
    }

    /// 走通「新建预约 → 保存 → 订单页出现这一张」的完整路径，且只建出一张单。
    ///
    /// 注意：这里发的 doubleTap **复现不了真人的快速连点**——把表单的防连点临时关掉
    /// 这条用例照样通过（2026-12-07 实测）。所以它只是端到端冒烟，不证明防连点有效；
    /// 「下一步」连跳的保护由单元测试 testRapidDoubleAdvanceDoesNotSkipAStep 覆盖。
    func testSavingNewOrderCreatesExactlyOneOrder() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        app.buttons["新建预约"].firstMatch.tap()
        let store = app.textFields["order.field.store"]
        XCTAssertTrue(store.waitForExistence(timeout: 6))
        store.tap()
        store.typeText("双击测试店\n")
        // 总价必填：不填会被表单校验拦下。
        let price = app.textFields["order.field.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 4), "新建表单应有「总价」输入框")
        price.tap()
        price.typeText("100")

        // 滚到表单底部的保存按钮。
        let save = app.buttons["order.save"].firstMatch
        var swipes = 0
        while !(save.exists && save.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(save.isHittable, "应能滚到保存按钮")

        save.doubleTap()
        XCTAssertTrue(app.buttons["取消"].firstMatch.waitForNonExistence(timeout: 8), "保存后表单应关闭")
        // 新建保存后会跳到行程页（月历右上角的「下个月」是行程页独有的）。
        waitForTripJump()
        XCTAssertTrue(app.buttons["下个月"].firstMatch.waitForExistence(timeout: 4), "新建保存后应跳到行程页")

        tabBarButton("订单").tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "order.row.", "双击测试店"))
        let appeared = rows.firstMatch.waitForExistence(timeout: 8)
        XCTAssertTrue(appeared, "订单页应出现刚建的单")
        XCTAssertEqual(rows.count, 1, "连点两下保存只能建一张单")
    }

    /// 多账号新建可以一次选中多个账号：每个账号各建一笔独立订单（同一单接了、要发给两个账号的场景）。
    /// 一个账号都不选要被拦下。这条能力重写时丢过一次，钉住它。
    func testNewOrderForMultipleAccountsCreatesOneOrderPerAccount() {
        XCTAssertTrue(tabBarButton("统计").waitForExistence(timeout: 12), "应出现底部标签栏")
        addAccount(named: "测试甲号")
        addAccount(named: "测试乙号")
        let close = app.buttons["关闭"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 4), "设置页应有关闭按钮")
        close.tap()
        XCTAssertTrue(tabBarButton("首页").waitForExistence(timeout: 6))
        tabBarButton("首页").tap()
        app.buttons["新建预约"].firstMatch.tap()

        let store = app.textFields["order.field.store"]
        XCTAssertTrue(store.waitForExistence(timeout: 6))
        store.tap()
        store.typeText("多号测试店\n")
        let price = app.textFields["order.field.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 4))
        price.tap()
        price.typeText("100")
        // 收起数字键盘，免得挡住下面的账号药丸。
        let done = app.buttons["keyboard.done"].firstMatch
        if done.waitForExistence(timeout: 2) { done.tap() }

        // 账号归属在第二组：先滚到它，再做多选。
        let first = app.buttons["order.account.1"]
        let second = app.buttons["order.account.2"]
        scrollTo(first)
        XCTAssertTrue(first.exists, "多账号时新建表单应有账号药丸")
        XCTAssertTrue(first.isSelected, "默认选中第一个账号")
        XCTAssertFalse(second.isSelected)
        let hint = app.staticTexts["order.account.multiHint"]
        XCTAssertFalse(hint.exists, "只选一个账号时不显示拆单提示")

        second.tap()
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(second.isSelected, "再点第二个账号应两个都选中")
        XCTAssertTrue(hint.waitForExistence(timeout: 4))
        XCTAssertEqual(hint.label, "保存后给这 2 个账号各建一笔订单")

        // 把两个都点掉：保存时应被拦下。
        first.tap()
        second.tap()
        XCTAssertFalse(first.isSelected)
        XCTAssertFalse(second.isSelected)
        app.buttons["order.save"].firstMatch.tap()
        let message = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "请至少选择一个账号")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 4), "一个账号都不选时应提示")
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "好")).firstMatch.tap()

        first.tap()
        second.tap()
        let save = app.buttons["order.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        // 提示条只显示 2.4 秒，而查询有约 1 秒起步延迟：得先开始找它，再去等表单关闭；
        // 反过来的话等表单关掉，提示条已经没了。
        let toast = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已添加 2 笔独立预约")).firstMatch
        save.tap()
        XCTAssertTrue(toast.waitForExistence(timeout: 6), "多账号建单应提示建了几笔")
        XCTAssertTrue(save.waitForNonExistence(timeout: 8), "保存后表单应关闭")
        XCTAssertTrue(app.buttons["下个月"].firstMatch.waitForExistence(timeout: 4), "新建保存后应跳到行程页")

        tabBarButton("订单").tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                    "order.row.", "多号测试店"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "订单页应出现刚建的两笔单")
        XCTAssertEqual(rows.count, 2, "两个账号应各建一笔")
        // 订单行的标签里带着账号名：每个账号名下应正好一笔。
        for name in ["测试甲号", "测试乙号"] {
            let mine = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@ AND label CONTAINS %@",
                                                        "order.row.", "多号测试店", "账号 \(name)"))
            XCTAssertEqual(mine.count, 1, "「\(name)」名下应正好有一笔")
        }
    }

    /// 金额键盘没有回车键：键盘上方要有「完成」，点一下收起键盘。
    func testNumericKeyboardHasDoneButtonThatDismissesIt() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        app.buttons["新建预约"].firstMatch.tap()
        let price = app.textFields["order.field.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 6))
        price.tap()
        price.typeText("88")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), "点了总价应弹出数字键盘")
        let done = app.buttons["keyboard.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4), "数字键盘上方应有「完成」")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4), "点「完成」后键盘应收起")
        XCTAssertEqual(price.value as? String, "88", "收起键盘不应改动已输入的金额")
    }

    /// 金额只收整数：点总价弹出的是没有小数点的数字键盘。
    func testMoneyFieldsUseIntegerKeyboard() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        app.buttons["新建预约"].firstMatch.tap()
        let price = app.textFields["order.field.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 6))
        price.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4), "点了总价应弹出数字键盘")
        let labels = Set(keyboard.keys.allElementsBoundByIndex.map(\.label))
        for digit in "0123456789" {
            XCTAssertTrue(labels.contains(String(digit)), "数字键盘应有「\(digit)」，实际按键：\(labels.sorted())")
        }
        for separator in [".", ",", "．", "。"] {
            XCTAssertFalse(labels.contains(separator), "金额只收整数，键盘上不应有小数点，实际按键：\(labels.sorted())")
        }
        app.buttons["keyboard.done"].firstMatch.tap()
        app.buttons["取消"].firstMatch.tap()
    }

    /// 设置页的门槛输入框也是数字键盘：同样要有「完成」收起键盘。
    func testSettingsMedalFieldHasDoneButton() {
        XCTAssertTrue(tabBarButton("统计").waitForExistence(timeout: 12), "应出现底部标签栏")
        tabBarButton("统计").tap()
        let gear = app.buttons["打开设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 6))
        gear.tap()

        // 勋章门槛在设置页中段：滚到能点到为止。
        let field = app.textFields["medal.busyOrders"]
        XCTAssertTrue(field.waitForExistence(timeout: 8), "设置页应有勋章门槛输入框")
        var swipes = 0
        while !field.isHittable && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), "点了门槛应弹出数字键盘")
        let done = app.buttons["keyboard.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4), "数字键盘上方应有「完成」")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 4), "点「完成」后键盘应收起")
    }

    /// 详情页抬头的联系方式里有电话时，可以点一下拨号。
    func testOrderDetailPhoneContactIsDialable() {
        XCTAssertTrue(app.staticTexts["今日安排"].waitForExistence(timeout: 8))
        app.buttons["新建预约"].firstMatch.tap()
        let store = app.textFields["order.field.store"]
        XCTAssertTrue(store.waitForExistence(timeout: 6))
        store.tap()
        store.typeText("拨号测试店\n")
        let price = app.textFields["order.field.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 4))
        price.tap()
        price.typeText("100")
        // 总价是数字键盘，没有回车：点浮钮收起再去填联系方式。
        app.buttons["keyboard.done"].firstMatch.tap()
        let contact = app.textFields["店长 / 电话"]
        // 表单是分组列表，屏幕外的行不会实例化：先滚到它出现，再断言在不在。
        var swipes = 0
        while !(contact.exists && contact.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(contact.waitForExistence(timeout: 4), "新建表单应有「联系方式」输入框")
        contact.tap()
        contact.typeText("张店长 138-0000-6678\n")
        let save = app.buttons["order.save"].firstMatch
        swipes = 0
        while !(save.exists && save.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        save.tap()
        XCTAssertTrue(app.buttons["取消"].firstMatch.waitForNonExistence(timeout: 8), "保存后表单应关闭")
        waitForTripJump()

        tabBarButton("订单").tap()
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "order.row.", "拨号测试店")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "订单页应出现刚建的单")
        row.tap()
        let link = app.links.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tel:")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 6), "详情页抬头的电话应是可以点的拨号链接")
        XCTAssertEqual(link.identifier, "tel:13800006678", "拨号链接应是去掉分隔符的号码")
    }

    /// 读屏标签：行内推进按钮要带商家名；里程碑节点要听得出状态。
    func testAdvanceControlsReadOutContextForVoiceOver() {
        XCTAssertTrue(tabBarButton("订单").waitForExistence(timeout: 12), "应出现底部标签栏")
        tabBarButton("订单").tap()
        let advance = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "标记")).firstMatch
        XCTAssertTrue(advance.waitForExistence(timeout: 8), "行内推进按钮的读屏标签应以「标记」开头")
        XCTAssertFalse(advance.label.hasSuffix("："), "读屏标签要带商家名，实际：\(advance.label)")

        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "order.row.")).firstMatch.tap()
        let node = app.buttons.matching(NSPredicate(format: "label == %@", "拍摄")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 6), "里程碑节点应能按名字找到")
        let value = node.value as? String ?? ""
        XCTAssertTrue(value == "下一步，点两下标记" || value.hasSuffix("，已完成"),
                      "里程碑节点要读出状态，实际：\(value)")
    }

    func testOrderDetailReflowsAtLargeTextSizes() {
        let categories = ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXXXL",
                          "UICTContentSizeCategoryAccessibilityXXXL"]
        for (index, category) in categories.enumerated() {
            app.terminate()
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", category]
            if index == 0 { app.launchArguments.append("-tanji-reset") }
            app.launch()
            XCTAssertTrue(tabBarButton("订单").waitForExistence(timeout: 12))
            tabBarButton("订单").tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 6))
            search.tap()
            search.typeText("栖里民宿\n")
            let row = app.buttons["order.row.12"]
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            row.tap()

            let published = app.buttons["order.milestone.publishedAt"]
            XCTAssertTrue(published.waitForExistence(timeout: 6))
            if index == 0 {
                published.tap()
                let completed = NSPredicate(format: "value ENDSWITH %@", "，已完成")
                expectation(for: completed, evaluatedWith: published)
                waitForExpectations(timeout: 6)
            }

            let first = app.buttons["order.milestone.shotAt"]
            let second = app.buttons["order.milestone.submittedAt"]
            XCTAssertTrue(first.exists)
            XCTAssertTrue(second.exists)
            let width = app.windows.firstMatch.frame.width
            for node in [first, second] {
                XCTAssertGreaterThan(node.frame.width, 0)
                XCTAssertGreaterThanOrEqual(node.frame.minX, 0)
                XCTAssertLessThanOrEqual(node.frame.maxX, width)
                XCTAssertTrue((node.value as? String ?? "").hasSuffix("，已完成"))
            }
            if index == 0 {
                XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 1)
            } else {
                XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY,
                                            "空间不足时轨道应纵向重排，而不是挤成一行")
            }
            if index == 2 {
                let status = app.descendants(matching: .any)["order.expected-payment-status"].firstMatch
                XCTAssertTrue(status.exists)
                XCTAssertLessThanOrEqual(status.frame.maxX, width)
                XCTAssertGreaterThan(status.frame.height, 60, "AX5 的长到账标签应换行显示")
            }
        }
    }

    func testSeparateReminderSubmissionsWithSameNotePersist() {
        XCTAssertTrue(tabBarButton("收款").waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        let followUp = button(containing: "记一次跟进")
        XCTAssertTrue(followUp.waitForExistence(timeout: 6))
        for _ in 0..<8 where !followUp.isHittable { app.swipeUp() }
        XCTAssertTrue(followUp.isHittable)
        followUp.tap()

        let summary = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "记录时间自动取现在")
        ).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 6))
        let text = summary.label
        let count = text.range(of: #"(?<=已催 )\d+"#, options: .regularExpression)
            .flatMap { Int(text[$0]) } ?? 0

        for expectedCount in (count + 1)...(count + 2) {
            let note = app.textFields["remind.note"]
            XCTAssertTrue(note.waitForExistence(timeout: 6))
            XCTAssertTrue(note.isEnabled)
            button(containing: "说月底统一结").tap()
            app.buttons["remind.save"].tap()
            XCTAssertTrue(note.waitForNonExistence(timeout: 6))
            followUp.tap()
            XCTAssertTrue(summary.waitForExistence(timeout: 6))
            XCTAssertTrue(summary.label.contains("已催 \(expectedCount) 次"))
        }

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(tabBarButton("收款").waitForExistence(timeout: 12))
        tabBarButton("收款").tap()
        XCTAssertTrue(followUp.waitForExistence(timeout: 6))
        for _ in 0..<8 where !followUp.isHittable { app.swipeUp() }
        followUp.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 6))
        XCTAssertTrue(summary.label.contains("已催 \(count + 2) 次"))
    }

    /// 账号表单和订单表单一样：有未保存的修改时关闭要先确认，不能一点就丢。
    func testAccountFormAsksBeforeDiscardingChanges() {
        XCTAssertTrue(tabBarButton("统计").waitForExistence(timeout: 12), "应出现底部标签栏")
        tabBarButton("统计").tap()
        let gear = app.buttons["打开设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 6))
        gear.tap()
        let add = app.buttons["account.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 6), "设置页应有「添加」账号入口")
        // 账号表单换成系统导航栏后，关闭按钮是左上角的「取消」；设置页仍是「关闭」，不会混淆。
        func formClose() -> XCUIElement {
            app.buttons["取消"].firstMatch
        }

        // 什么都没填：直接关闭。新建账号的默认标识色是程序设的，不算改动。
        add.tap()
        let nameField = app.textFields["account.field.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 6))
        formClose().tap()
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 6), "没填内容时应直接关闭账号表单")

        // 填了内容：先确认。
        add.tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 6))
        nameField.tap()
        nameField.typeText("测试账号")
        formClose().tap()
        let discard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "放弃修改")).firstMatch
        let keepEditing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "继续编辑")).firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 4), "有未保存的修改时应先确认")
        keepEditing.tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 4), "选「继续编辑」应留在表单")
        XCTAssertEqual(nameField.value as? String, "测试账号", "选「继续编辑」后已填内容要还在")
        formClose().tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 4))
        discard.tap()
        XCTAssertTrue(nameField.waitForNonExistence(timeout: 6), "放弃后应回到设置页")
    }

    /// 系统通知权限被拒时，app 里的提醒开关即使开着也发不出提醒：设置页要如实标「未生效」。
    /// XCUITest 没法重置通知权限，用 Debug 启动参数把通知中心换成「已被拒」的假实现。
    func testSettingsFlagsReminderWhenSystemPermissionDenied() {
        app.launchArguments = ["-tanji-reset", "-tanji-notify-denied"]
        app.launch()
        XCTAssertTrue(tabBarButton("统计").waitForExistence(timeout: 12), "应出现底部标签栏")
        tabBarButton("统计").tap()
        let gear = app.buttons["打开设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 6))
        gear.tap()
        let badge = app.staticTexts["未生效"].firstMatch
        var swipes = 0
        while !badge.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(badge.waitForExistence(timeout: 6), "系统权限被拒时，提醒开关开着也要标「未生效」")
    }
}
