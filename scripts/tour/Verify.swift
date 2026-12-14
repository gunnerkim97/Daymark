import AppKit
import WebKit

// Exercise only the generated offline guide. Use an invisible, nonpersistent
// WebKit view with navigation restricted to the one local HTML file.
@MainActor final class Check: NSObject, WKNavigationDelegate {
    let file: URL
    let output: URL
    let web: WKWebView
    let window: NSWindow
    var loaded = false
    var error: Error?

    init(file: URL, output: URL) {
        self.file = file
        self.output = output
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let area = NSRect(x: 0, y: 0, width: 1370, height: 984)
        web = WKWebView(frame: area, configuration: config)
        window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = web
        window.setFrameOrigin(.init(x: -18_000, y: -18_000))
        window.orderBack(nil)
        web.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url, target.isFileURL,
              target.standardizedFileURL.path == file.standardizedFileURL.path else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.error = error
    }

    struct Failure: Error { let message: String }
    func check(_ js: String, _ message: String) async throws {
        let result = try await web.evaluateJavaScript("(() => { \(js) })()")
        guard result as? Bool == true else { throw Failure(message: message + " failed") }
        print("Passed " + message)
    }
    func shot(_ name: String) async throws {
        guard window.frame.maxX < 0 && window.alphaValue == 0 else {
            throw Failure(message: "Unexpected visible window.")
        }
        try await Task.sleep(for: .milliseconds(320))
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        let picture = try await web.takeSnapshot(configuration: config)
        guard let tiff = picture.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw Failure(message: "Unable to capture the guide.")
        }
        try data.write(to: output.appendingPathComponent(name + ".png"))
    }

    func verifyPlan() async throws {
        try await check("""
            return plans.length===5 && jobs.length===6 && $('rows').children.length===6 &&
                document.querySelectorAll('.block').length===6 && $('proof').textContent==='Shortest verified' &&
                plan.duration===55 && $('free').textContent==='0 GiB of 12 GiB' && $('active').textContent==='2 of 3';
            """, "Six jobs, five estimates and initial memory use")
        try await shot("capacity")
        try await check("""
            const cards=document.querySelectorAll('.option');
            for(const [i,minutes] of [55,55,55,64,38].entries()){
                cards[i].click();
                if(plan.duration!==minutes || cards[i].getAttribute('aria-pressed')!=='true')return false;
                for(let t=0;t<=minutes;t++){
                    $('at').value=t;$('at').dispatchEvent(new Event('input'));
                    if(minute!==t || memoryAt(t)>plan.memoryMiB || activeAt(t).length>plan.slots)return false;
                }
            }
            cards[0].click();document.querySelector('.block[data-index="2"]').click();
            return minute===24 && chosen==='B' && $('reason').textContent.includes('waits 24 min') &&
                $('free').textContent==='6 GiB of 12 GiB' && $('active').textContent==='1 of 3';
            """, "Timeline selection and every memory interval")
        try await check("""
            const deadline=$('deadline'), button=$('loadTarget');
            const input=n=>{deadline.value=n;deadline.dispatchEvent(new Event('input'))};
            if($('target').hidden||$('minimum').textContent!=='10 GiB'||deadline.value!=='55')return false;
            input(37);
            if(!button.disabled||!$('cost').textContent.includes('38 min'))return false;
            input(0);
            if(!button.disabled||deadline.getAttribute('aria-invalid')!=='true')return false;
            input(41);
            if(button.disabled||$('minimum').textContent!=='14 GiB')return false;
            button.click();
            if(plan.duration!==41||plan.memoryMiB!==14336||minute!==0)return false;
            for(const [i,b] of Array.from(document.querySelectorAll('.threshold')).entries()){
                b.click();button.click();
                if(plan!==thresholds[i]||b.getAttribute('aria-pressed')!=='true')return false;
            }
            input(55);document.querySelectorAll('.option')[0].click();
            $('target').scrollIntoView({block:'center'});
            return plan.duration===55 && thresholds.length===6;
            """, "Minimum allowance, infeasible targets and six timeline changes")
        try await Task.sleep(for: .milliseconds(180))
        try await shot("capacity-target")
        window.setContentSize(NSSize(width: 390, height: 820))
        try await Task.sleep(for: .milliseconds(250))
        try await check("""
            window.scrollTo(0,0);
            document.querySelectorAll('.option')[4].click();
            $('rows').querySelector('[data-index="6"] button').click();
            return plan.duration===38 && chosen==='F' && minute===32 && innerWidth<=400 &&
                document.documentElement.scrollWidth<=innerWidth;
            """, "Handheld job comparison and detail")
        try await shot("capacity-mobile")
        window.orderOut(nil)
    }

    func verifyReplay() async throws {
        try await check("""
            return current.id==='KR04' && cases.length===20 && Object.keys(data.notes).length===34 &&
             $('list').children.length===20 && engine==='qwen' && $('body').textContent.includes('does not require') &&
             $('matrix').querySelectorAll('.good').length===1 && $('stats').textContent.includes('23 / 24');
            """, "Twenty cases, original quotations and model selection")
        try await shot("replay")
        try await check("""
            const row=$('matrix').querySelector('[data-source="Ledger 028"]');
            if(!row)return false;
            row.click();
            if(selected!=='Ledger 028'||$('body').textContent!==data.notes['Ledger 028'])return false;
            $('missing').click();
            if(!$('questions').textContent.includes('hosts')||!$('matrix').querySelector('.warning')||
                $('matrix').querySelector('.good')||$('status').textContent!=='Unanswered')return false;
            $('text').click();
            if(!$('stats').textContent.includes('4 / 24')||!$('noise').textContent.includes('17 of 18'))return false;
            $('ko').click();
            return $('status').textContent==='답 없음' && document.documentElement.lang==='ko';
            """, "Inspect a distractor, an unanswered question and text-only coverage")
        try await shot("replay-ko")
        try await check("""
            $('filter').value='no-match-840';$('filter').dispatchEvent(new Event('input'));
            $('list').firstChild.click();if($('list').children.length!==20)return false;
            $('filter').value='TC-803C';$('filter').dispatchEvent(new Event('input'));
            $('filter').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter'}));
            if(current.id!=='ER06')return false;
            $('filter').value='';$('filter').dispatchEvent(new Event('input'));
            $('en').click();$('qwen').click();return true;
            """, "Keyboard search, reset and exact code match")
        window.setContentSize(NSSize(width: 390, height: 820))
        try await Task.sleep(for: .milliseconds(220))
        try await check("""
            $('mobile').value="KR04";$('mobile').dispatchEvent(new Event('change'));
            return current.id==='KR04' && innerWidth<400 && document.documentElement.scrollWidth<=innerWidth
            """, "Handheld source matrix")
        try await shot("replay-mobile")
        try await check("""
            for(const mode of ['en','ko']){
                $(mode).click();let ranks=0;
                for(const c of cases){
                    visit(c);
                    for(const e of ['text','qwen'])for(const q of ['ask','missing']){
                        $(e).click();$(q).click();
                        const runs=pair(c[q],e);
                        const wanted=runs.reduce((n,r)=>n+r.sources.length,0);
                        const marked=runs.reduce((n,r)=>n+r.positions.length,0);
                        if($('matrix').querySelectorAll('.rank .badge').length!==wanted ||
                          $('matrix').querySelectorAll('.rank .good,.rank .warning').length!==marked ||
                          document.documentElement.scrollWidth>innerWidth || $('tip').textContent!==c.guide[q][lang])return false;
                        ranks+=wanted;
                    }
                }
                if(ranks!==423)return false;
            }
            return true;
            """, "All 423 result positions in both languages at phone width")
        window.orderOut(nil)
    }

    func run(plan: Bool, replay: Bool) async throws {
        guard file.isFileURL, file.pathExtension == "html", FileManager.default.fileExists(atPath: file.path) else {
            throw Failure(message: "Choose the local tour.")
        }
        web.loadFileURL(file, allowingReadAccessTo: file)
        for _ in 0..<500 where !loaded && error == nil { try await Task.sleep(for: .milliseconds(100)) }
        if let error { throw error }
        guard loaded else { throw Failure(message: "Guide did not open.") }
        if plan { try await verifyPlan(); return }
        if replay { try await verifyReplay(); return }
        try await check("""
            return document.querySelectorAll('#links button').length === 46 &&
                $('walk').options.length === 8 && $('shot').naturalWidth >= 1220 &&
                $('title').textContent === 'Dashboard' && document.documentElement.scrollWidth <= innerWidth;
            """, "All 46 pages and seven walks")
        try await shot("guide")
        try await check("""
            const search=$('search');
            const tests=all.flatMap(k=>[ [pages[k].title,k], [pages[k].ko,k], [k,k] ]);
            tests.push(['Knowledge   Graph','memory'], ['지식 그래프','memory'], ['Journal','diary'],
                       ['작업 공간 지도','workspaceMap'], ['Gemini CLI','agents']);
            for (const [term,k] of tests) {
                search.value=term; search.dispatchEvent(new Event('input'));
                if ($('links').querySelector('button')?.dataset.key!==k) return false;
                search.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));
                if(current!==k || search.value!=='')return false;
            }
            return true;
            """, "Enter opens all English and Korean titles, page keys and aliases")
        try await check("""
            $('search').value='memory'; $('search').dispatchEvent(new Event('input'));
            if(!$('links').querySelector('[data-key="memory"]')) return false;
            $('links').querySelector('[data-key="memory"]').click();
            $('ko').click(); $('dark').click();
            return current==='memory' && lang==='ko' && document.documentElement.lang==='ko' &&
                $('shot').getAttribute('src')===pages.memory.dark && $('title-alt').textContent==='Memory';
            """, "Search, Korean and dark preview")
        try await shot("memory")
        try await check("""
            if ($('enlarge').getBoundingClientRect().top < $('shot').getBoundingClientRect().bottom) return false;
            $('enlarge').click(); $('size').click();
            let ok=$('viewer').open && $('big').classList.contains('actual');
            $('lnext').click();
            ok=ok && $('big').getAttribute('src')===pages.research.dark &&
                !$('big').classList.contains('actual');
            $('close').click();
            return ok && !$('viewer').open;
            """, "Full-size image and next preview")
        try await check("""
            for(let n=0;n<walks.length;n++){
                $('walk').value=String(n); $('walk').dispatchEvent(new Event('change'));
                for (const key of split(walks[n])) {
                    if(current!==key || !pages[current].try_ko || !$('links').querySelector('[aria-current]'))return false;
                    $('suggest').click();
                }
                if(tour!==-1 || current!=='dashboard')return false;
            }
            return true;
            """, "Walks return to the guide")
        window.setContentSize(NSSize(width: 390, height: 820))
        try await Task.sleep(for: .milliseconds(300))
        try await check("""
            $('walk').value='1';$('walk').dispatchEvent(new Event('change'));
            $('suggest').click(); $('suggest').click();
            return current==='diary' && innerWidth<=400 &&
                document.documentElement.scrollWidth<=innerWidth && $('browse').getBoundingClientRect().width>0;
            """, "Handheld layout")
        try await shot("diary-mobile")
        try await check("""
            $('browse').click();
            $('search').value='no-match-98453';$('search').dispatchEvent(new Event('input'));
            if($('zero').hidden || !$('layout').classList.contains('open'))return false;
            $('reset').click();
            return current==='dashboard' && $('search').value==='' && !$('layout').classList.contains('open');
            """, "Clear an unmatched search")
        try await check("""
            for(const language of ['ko','en']){
                $(language).click();
                for(const page of all) {
                    visit(page,true);
                    if($('title').textContent!==nameOf(page) || document.documentElement.scrollWidth>innerWidth ||
                       !$('tryText').textContent || $('shot').getAttribute('src')!==pages[page][mode])return false;
                }
            }
            return true;
            """, "Page labels and width in both languages")
        window.orderOut(nil)
    }
}

@main @MainActor enum Boot {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let plan = CommandLine.arguments.count == 4 && CommandLine.arguments.last == "--capacity"
        let replay = CommandLine.arguments.count == 4 && CommandLine.arguments.last == "--replay"
        guard CommandLine.arguments.count == 3 || plan || replay else { print("Supply an HTML file and screenshot directory."); exit(2) }
        Task { @MainActor in
            let job = Check(file: URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL,
                            output: URL(fileURLWithPath: CommandLine.arguments[2]))
            do { try await job.run(plan: plan, replay: replay); exit(0) }
            catch { print("Guide verification failed", error); exit(1) }
        }
        app.run()
    }
}
