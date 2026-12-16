function studyFlowEducationPage(collector, kind, termId, androidGrades = false, manualGrades = false, examDiagnostics = false) {
    const origin = "https://jwxt.nwpu.edu.cn";
    const paths = {
        terms: "/student/for-std/course-table",
        schedule: "/student/for-std/course-table",
        exams: "/student/for-std/exam-arrange",
        grades: "/student/for-std/grade/sheet"
    };
    const base = paths[kind];
    const validBases = kind === "terms" ? [base, paths.grades] : [base];
    const matched = path => validBases.find(prefix => path === prefix || path.startsWith(prefix + "/"));
    const matches = path => !!matched(path);
    let gradeTrace, gradeShape, gradeAction, scheduleTrace;
    const result = (status, active, detail = {}) => {
        const path = active?.location.pathname;
        const route = path && matched(path);
        return {
            ...detail, status,
            ...(androidGrades && kind === "grades" ? {
                gradeTrace: { ...gradeTrace, action: gradeAction },
                shape: detail.shape ?? gradeShape
            } : {}),
            ...(scheduleTrace ? { scheduleTrace } : {}),
            diagnosis: {
                source: active ? "official_school" : "unrecognized",
                route: route ? route + (path !== route && path !== route + "/" ? "/:detail" : "") : null,
                frame: active ? (active === window ? "top" : "frame") : null,
                ready: active?.document.readyState === "complete"
            }
        };
    };
    if (!base || location.origin !== origin || !location.pathname.startsWith("/student/"))
        return result("wrong_page");

    const contexts = [window];
    for (let index = 0; index < contexts.length && contexts.length < 12; index++) {
        for (const frame of contexts[index].document.querySelectorAll("iframe, frame")) {
            if (!frame.getClientRects().length) continue;
            try {
                const child = frame.contentWindow;
                if (child?.location.origin === origin && !contexts.includes(child)) contexts.push(child);
            } catch { /* Cross-origin frames are outside the capture scope. */ }
            if (contexts.length >= 12) break;
        }
    }
    if (contexts.some(active => /\/login(?:[./]|$)|\/sso-login(?:\/|$)/.test(active.location.pathname) ||
        [...active.document.querySelectorAll("input[type=password]")].some(input => input.getClientRects().length)))
        return result("unauthenticated");

    const pages = contexts.filter(active => matches(active.location.pathname));
    const active = pages.find(candidate => candidate.document.querySelector(
        kind === "grades" ? "form, select, table" : kind === "exams" ? "#exams" : ".courseTable, select",
    )) ?? pages[0];
    if (!active && (kind === "schedule" || kind === "terms") && location.pathname === "/student/home") {
        // The official home opens this link as a tab with its timetable iframe.
        // A catalogue loaded outside that tab does not establish timetable coverage.
        const opened = Symbol.for("StudyFlow.openedOfficialTimetable");
        const links = [...document.querySelectorAll("a[href]")]
            .filter(link => link.getClientRects().length && link.origin === origin &&
                link.pathname.replace(/\/$/, "") === paths.schedule);
        if (!window[opened] && links.length) {
            window[opened] = true;
            links[0].click();
        }
    }
    if (!active) return result("awaiting_route");
    const doc = active.document;
    if (doc.readyState === "loading") return result("loading", active);
    const restriction = /^(?:(?:403|412|429)\s*[:：-]?\s*)?(?:访问受限|请求过于频繁|Precondition Failed|Too Many Requests)(?:$|[\s：:。.!！])/i;
    if ([doc.title, doc.querySelector("h1")?.innerText, doc.body?.innerText]
        .some(text => restriction.test((text ?? "").trim().slice(0, 200))))
        return result("restricted", active, { reason: "page", phase: "business" });

    const liveSemesters = Array.isArray(active.semesters) && active.semesters.length <= 500
        ? active.semesters : null;
    const semesterFields = ["id", "code", "nameZh", "name", "startDate", "endDate"];
    const liveSemesterScript = liveSemesters?.length ? "var semesters = " + JSON.stringify(
        liveSemesters.filter(term => term && typeof term === "object")
            .map(term => Object.fromEntries(semesterFields
                .filter(key => typeof term[key] === "string" && term[key].length <= 160 || typeof term[key] === "number")
                .map(key => [key, term[key]])))
    ) + ";" : null;
    const semesterScript = (liveSemesterScript?.length <= 160000 ? liveSemesterScript : null) ??
        [...doc.scripts].map(script => script.textContent)
        .map(text => text.match(/(?:var|const|let)\s+semesters\s*=\s*(?:JSON\.parse\(\s*(?:'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")\s*\)|\[[\s\S]*?\]\s*;)/)?.[0])
        .find(text => text && text.length <= 160000);
    const shown = element => !!element?.getClientRects().length &&
        active.getComputedStyle(element).visibility !== "hidden";
    const semesterSelects = [...doc.querySelectorAll("select")].filter(select =>
        shown(select) && (
            /^(semester|semesterId|semester-id)$/i.test(select.name) ||
            /^(semester|semesterId|semester-id)$/i.test(select.id) ||
            [...select.options].some(option => /^\d{1,12}$/.test(option.value) &&
                /20\d{2}.*20\d{2}|20\d{2}年?[春秋夏冬]|第[一二三四12]学期/.test(option.textContent))
        ));
    const semesterSelect = semesterSelects.length === 1 ? semesterSelects[0] : null;
    // The official tool can replace its select with Selectize and hide the original control.
    const official = kind === "exams" ? null :
        doc.querySelector("#allSemesters, #semesterId, select[name=semesterId], select[name=semester]");
    const selectize = official?.selectize;
    const selection = () => String(selectize?.getValue?.() ?? official?.value ??
        semesterSelect?.value ?? "");
    if (kind === "terms") {
        const explicit = doc.querySelector("[data-current-semester-id]")?.getAttribute("data-current-semester-id");
        const current = liveSemesters?.filter(term => term?.isCurrent === true) ?? [];
        const currentTermId = String(explicit || (current.length === 1 ? current[0].id : ""));
        return semesterScript
            ? result("ok", active, {
                semesterScript, termId: /^\d{1,12}$/.test(selection()) ? selection() : null,
                currentTermId: /^\d{1,12}$/.test(currentTermId) ? currentTermId : null
            })
            : result("awaiting_data", active);
    }
    const allGrades = kind === "grades" && termId === null;
    if (!allGrades && !/^\d{1,12}$/.test(termId)) return result("term_unavailable", active);
    const response = kind === "schedule" || kind === "grades"
        ? collector(kind === "schedule" ? "scheduleResponse" : "gradeResponse", active, termId)
        : {};
    gradeTrace = response.gradeTrace;
    gradeShape = response.shape;
    scheduleTrace = response.scheduleTrace;
    const terminalResponse = ["restricted", "unauthenticated", "ok", "empty", "parse_error"]
        .includes(response.status);
    const catalogOnly = kind === "schedule" && response.status === "ok" &&
        response.structured?.lessons?.length && !response.structured.activities?.length;
    if ((kind === "schedule" && terminalResponse && response.structured?.activities?.length) ||
        ["restricted", "unauthenticated"].includes(response.status))
        return result(response.status, active, response);
    if (response.status === "loading") return result("loading", active);

    const control = selectize ? official : semesterSelect;
    if (androidGrades && manualGrades && kind === "grades") {
        gradeAction = "manual";
        if (["ok", "empty"].includes(response.status))
            return result("partial", active, response);
        const data = collector("grades", active);
        if (["ok", "empty", "partial"].includes(data.status)) {
            const scoped = /^\d{1,12}$/.test(selection()) ? selection() : null;
            const records = data.records.filter(row => row.rawGrade &&
                !/未发布|未出|待发布|未录入/.test(row.rawGrade + (row.gradeStatus ?? "")))
                .map(row => ({ ...row, semester: row.semester || scoped }));
            return result("partial", active, { records, shape: "table" });
        }
        return result("awaiting_data", active);
    }
    const gradeLinks = () => [...doc.querySelectorAll("a[href]")].flatMap(link => {
        const url = new URL(link.href);
        if (url.origin !== origin || url.username || url.password) return [];
        const id = /^\/student\/for-std\/grade\/sheet\/semester-index\/(\d{1,12})\/?$/.exec(url.pathname)?.[1];
        return id ? [{ id, link }] : [];
    });
    const gradeRoute = () => kind === "grades" && !allGrades && selection() !== termId &&
        active.location.pathname.replace(/\/$/, "") !== paths.grades + "/semester-index/" + termId
        ? gradeLinks().find(entry => entry.id === termId)?.link : null;
    const gradeOptions = () => selectize
        ? Object.entries(selectize.options ?? {}).filter(([, option]) => !option.disabled)
            .map(([id, option]) => ({ id, label: option.text }))
        : [...(control?.options ?? [])].filter(option => !option.disabled)
            .map(option => ({ id: option.value, label: option.textContent }));
    const allOption = allGrades ? gradeOptions().find(option =>
        /^(全部(?:学期|成绩)?|所有(?:学期|成绩)?|不限)$/.test(String(option.label).trim())) : null;
    const gradeTerms = () => [...gradeOptions(), ...gradeLinks().map(({ id, link }) =>
        ({ id, label: link.textContent.trim() }))].filter(option => /^\d{1,12}$/.test(option.id))
        .slice(0, 160).map(option => ({ id: option.id, label: String(option.label ?? "").slice(0, 100) }));
    const gradeDetail = () => ({ terms: gradeTerms(), semesterScript, shape: response.shape });
    const observedGroups = Object.keys(response.structured?.semesterId2studentGrades ?? {});
    const coversOffered = gradeTerms().every(option => observedGroups.includes(option.id));
    if (kind === "grades" && terminalResponse && !allGrades && response.status !== "parse_error")
        return result(response.status, active, response);
    if (allGrades && terminalResponse && response.status !== "parse_error" && response.observedScope === "" &&
        coversOffered && (observedGroups.filter(id => /^\d{1,12}$/.test(id)).length > 1 ||
            allOption && selection() === allOption.id)) {
        const verifiedScope = allOption && selection() === allOption.id || gradeTerms().length > 0;
        return result(response.status, active, { ...response, ...gradeDetail(),
            gradeCoverage: verifiedScope ? "archive" : "grouped" });
    }
    const target = allGrades ? allOption?.id : termId;

    const root = () => kind === "schedule"
        ? pages.map(frame => frame.document.querySelector("table.courseTable")).find(Boolean)
        : doc.querySelector(kind === "exams" ? "table#exams" : "table");
    const key = Symbol.for("StudyFlow.educationPageRequest");
    const run = active[key] ??= { kind, termId, changedAt: 0, before: "", query: false, startedAt: Date.now() };
    gradeAction = run.gradeAction;
    if (run.kind !== kind || run.termId !== termId) return result("term_unavailable", active);

    const gradeLink = gradeRoute();
    if (gradeLink && !run.changedAt && !run.query) {
        run.query = true;
        gradeAction = run.gradeAction = "term_link";
        active.location.assign(gradeLink.href);
        return result("awaiting_data", active);
    }

    if (control && target != null && selection() !== target) {
        if (run.changedAt) return result("awaiting_data", active);
        const option = selectize ? selectize.options?.[target] :
            [...control.options].find(option => option.value === target && !option.disabled);
        if (!option || option.disabled) return result("term_unavailable", active);
        run.before = root()?.innerText ?? "";
        run.changedAt = Date.now();
        if (kind === "grades") gradeAction = run.gradeAction = "term_select";
        if (selectize) selectize.setValue(target);
        else {
            control.value = target;
            control.dispatchEvent(new active.Event("change", { bubbles: true }));
        }
        return result("awaiting_data", active);
    }

    const publishedGrades = rows => (rows ?? []).filter(row => row.rawGrade &&
        !/未发布|未出|待发布|未录入/.test(row.rawGrade + (row.gradeStatus ?? "")));
    const data = collector(kind, active, termId, examDiagnostics);
    if (data.status === "restricted" || data.status === "unauthenticated")
        return result(data.status, active);
    if (run.changedAt && Date.now() - run.changedAt < 600)
        return result("awaiting_data", active);
    const current = root();
    const changed = !run.changedAt || !!current && current.innerText !== run.before;
    const scheduleNotReady = kind === "schedule" && !["ok", "partial", "empty"].includes(data.status);
    if ((kind === "grades" || !changed || !current || scheduleNotReady) && !run.query) {
        const wrapper = control?.form ?? doc;
        const selector = androidGrades && kind === "grades"
            ? 'button, input[type=submit], input[type=button], a[role=button], a.btn'
            : 'button, input[type=submit], input[type=button]';
        const queryLabel = androidGrades && kind === "grades"
            ? /^(查询|搜索|检索|查询成绩|成绩查询)$/
            : kind === "schedule" ? /^(查询|搜索|检索|查询课表|课表查询)$/ : /^(查询|搜索|检索)$/;
        const buttons = [...wrapper.querySelectorAll(selector)]
            .filter(button => shown(button) && !button.disabled &&
                queryLabel.test((button.innerText || button.value || "").trim()) &&
                (button.tagName !== "A" ||
                    /^(?:#|javascript:void\(0\);?)?$/i.test(button.getAttribute("href") ?? "")));
        if (buttons.length === 1) {
            const form = buttons[0].form;
            if (!form || matches(new URL(form.action, active.location.href).pathname) &&
                    new URL(form.action, active.location.href).origin === origin) {
                run.query = true;
                if (kind === "grades") gradeAction = run.gradeAction = "query";
                buttons[0].click();
                return result("awaiting_data", active);
            }
        }
    }
    if (kind !== "exams" && Date.now() - run.startedAt < 900)
        return result("awaiting_data", active);
    if (allGrades) {
        const pageReady = changed && !current?.closest('[aria-busy=true]');
        const terms = gradeTerms();
        const scopedId = /^\d{1,12}$/.test(selection()) ? selection() : null;
        const records = pageReady ? publishedGrades(data.records).map(row =>
            ({ ...row, semester: row.semester || scopedId })) : [];
        const domStatus = pageReady ? data.status : "awaiting_data";
        if (allOption && selection() === allOption.id && ["ok", "empty"].includes(domStatus))
            return result(records.length ? "ok" : "empty", active,
                { records, ...gradeDetail(), gradeCoverage: "archive", shape: "table" });
        const detail = { ...response, ...gradeDetail(), records,
            skipped: (response.skipped ?? 0) + (data.invalid ?? 0),
            shape: response.shape ?? (data.records ? "table" : "unknown"),
            gradeCoverage: "unverified" };
        // Preserve any proven groups even when the catalog exposes more terms.
        if (Date.now() - run.startedAt < 2000)
            return result("awaiting_data", active, gradeDetail());
        if (terms.length || semesterScript || records.length || terminalResponse)
            return result("term_catalog", active, detail);
        return result("awaiting_data", active, gradeDetail());
    }
    if (kind === "schedule" && Array.isArray(response.structured?.activities) &&
        !response.structured.activities.length && !data.records?.length)
        return result("empty", active, { ...response, termScoped: true });
    const selectedScope = selection() === termId || data.termId === termId;
    if (kind === "schedule" && changed && selectedScope && data.status === "empty" &&
        !current?.closest('[aria-busy=true]'))
        return result("empty", active, { ...response, termScoped: true });
    if (catalogOnly && (!changed || current?.closest('[aria-busy=true]') ||
        !["ok", "partial"].includes(data.status) || !selectedScope)) {
        // The official catalogue response can precede the timetable. Do not
        // finish the read while the timetable request or DOM is still settling.
        const waiting = Date.now() - Math.max(run.startedAt, run.changedAt) < 5500;
        return result(waiting ? "awaiting_data" : "partial", active, {
            ...response,
            scheduleEvidence: {
                table: !!current,
                cells: current?.querySelectorAll("td.td-content").length ?? 0,
                query: run.query
            }
        });
    }
    const examDetail = examDiagnostics && kind === "exams" ? { examTrace: data.examTrace } : {};
    if (!changed || current?.closest('[aria-busy=true]')) return result("awaiting_data", active, examDetail);
    if (!["ok", "empty", "partial"].includes(data.status))
        return result(data.status === "unrecognized_page" ? "awaiting_data" : data.status, active, examDetail);
    if (kind === "exams") {
        const selected = semesterSelect?.value === termId && !!termId;
        const scoped = selected || (!semesterSelects.length &&
            (data.emptyScope === "unfinished" || data.status === "ok"));
        const full = data.examComplete === true && scoped && !!current &&
            doc.readyState === "complete" && ["ok", "empty"].includes(data.status);
        if (full) {
            const signature = JSON.stringify([termId, data.status, data.emptyScope, data.records]);
            if (run.examSignature !== signature) {
                run.examSignature = signature;
                return result("awaiting_data", active, examDetail);
            }
        }
        return result(data.status, active, {
            ...examDetail, records: data.records, emptyScope: data.emptyScope,
            examCapturedAt: Date.now(), examComplete: full, examTermId: termId, examCount: data.records?.length,
            termScoped: data.emptyScope !== "unfinished" && selected
        });
    }
    const scoped = selectedScope ||
        (kind === "grades" && active.location.pathname.replace(/\/$/, "") === paths.grades + "/semester-index/" + termId);
    if (!scoped) return result("term_unavailable", active);
    const records = kind === "grades"
        ? publishedGrades(data.records).map(row => ({ ...row, semester: termId })) : data.records;
    const status = records.length || data.status === "partial" ? data.status :
        kind === "grades" && data.records.length ? "empty" : data.status === "ok" ? "parse_error" : data.status;
    if (catalogOnly) return result("ok", active, { ...response, records, domSchedule: true, termScoped: true });
    return result(status, active, { records, source: "official_page_dom",
        termScoped: scoped, ...(kind === "grades" ? { skipped: data.invalid ?? 0 } : {}) });
}
