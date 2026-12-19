function studyFlowEducation(kind, window = globalThis.window, termId = null, examDiagnostics = false) {
    const { document, location, XMLHttpRequest } = window;
    const operation = kind;
    if (["observeGrades", "gradeResponse"].includes(kind)) kind = "grades";
    if (["observeSchedule", "scheduleResponse"].includes(kind)) kind = "schedule";
    const bases = {
        schedule: "/student/for-std/course-table",
        exams: "/student/for-std/exam-arrange",
        grades: "/student/for-std/grade/sheet"
    };
    const base = bases[kind];
    const text = value => String(value ?? "").replace(/[\s\u00a0]+/g, " ").trim();
    const trusted = url => url.origin === "https://jwxt.nwpu.edu.cn" &&
        (url.pathname === base || url.pathname.startsWith(base + "/"));
    const failure = (status, reason) => ({ status, reason });
    if (!base || !trusted(location)) return failure("wrong_page", "页面地址与所选功能不匹配。");

    const shown = element => !!element && !!element.getClientRects().length &&
        element.ownerDocument.defaultView.getComputedStyle(element).visibility !== "hidden";
    const read = element => shown(element) ? text(element.innerText) : "";
    const short = value => text(value).slice(0, 250) || null;
    const number = value => /^-?\d+(\.\d+)?$/.test(text(value)) ? Number(value) : null;
    const one = (element, selector) => read(element.querySelector(selector));
    const observationKey = Symbol.for("StudyFlow.officialEducationResponses");
    const observing = operation === "observeGrades" || operation === "observeSchedule";
    const responseOnly = operation === "gradeResponse" || operation === "scheduleResponse";
    if (observing || responseOnly) {
        const validTerm = /^\d{1,12}$/.test(termId);
        if (!validTerm && !(kind === "grades" && termId === null)) return failure("term_unavailable", "学期标识未知。");
        const getObservation = () => {
            const existing = window[observationKey];
            if (existing) return existing;
            const observation = { kind, termId, restricted: 0, expired: false,
                pending: 0, payload: null, lessons: [], semester: null, skipped: 0, scope: null, shape: null,
                receivedAt: 0,
                requests: 0, responses: 0, installedAt: window.performance?.now() ?? 0,
                diagnostics: null };
            window[observationKey] = observation;
            const routeFor = url => {
                try {
                    const response = new window.URL(url, location.href);
                    if (response.origin !== location.origin || response.username || response.password) return null;
                    if (kind === "grades") {
                        const scope = response.searchParams.get("semester");
                        return /^\/student\/for-std\/grade\/sheet\/info\/\d{1,20}\/?$/.test(response.pathname) &&
                            (!scope || scope === termId || termId === null && /^\d{1,12}$/.test(scope))
                            ? "grades:" + (scope || "") : null;
                    }
                    if (/^\/student\/for-std\/course-table\/get-data\/?$/.test(response.pathname))
                        return "catalog";
                    const schedule = /^\/student\/for-std\/course-table\/semester\/(\d{1,12})\/print-data\/\d{1,20}\/?$/.exec(response.pathname);
                    if (schedule?.[1] === termId) return "schedule";
                    const semester = /^\/student\/ws\/semester\/get\/(\d{1,12})\/?$/.exec(response.pathname);
                    return semester?.[1] === termId ? "semester" : null;
                } catch { return null; }
            };
            const inspect = (request, finalUrl, status) => {
                if (!request) return null;
                const matched = routeFor(finalUrl) === request;
                if (matched) observation.responses++;
                if (matched && [403, 412, 429].includes(status)) observation.restricted = status;
                if ([401, 419].includes(status)) observation.expired = true;
                try {
                    if (new window.URL(finalUrl, location.href).hostname === "uis.nwpu.edu.cn" ||
                        new window.URL(finalUrl, location.href).pathname === "/student/login")
                        observation.expired = true;
                } catch { /* Unusable response address. */ }
                return status === 200 && matched ? request : null;
            };
            const object = value => value && typeof value === "object" && !Array.isArray(value);
            const clean = (value, limit = 250) => typeof value === "string" && value.length <= limit
                ? value.trim() || null : typeof value === "number" && Number.isFinite(value) ? value : null;
            const pick = (value, keys) => Object.fromEntries(keys.map(key => [key, clean(value?.[key])]));
            const label = value => {
                if (typeof value === "string") return clean(value);
                if (Array.isArray(value)) return value.slice(0, 16).map(labelItem).filter(Boolean).join("、") || null;
                return labelItem(value);
            };
            const labelItem = value => typeof value === "boolean" ? value
                : typeof value === "string" ? clean(value)
                : clean(value?.nameZh) ?? clean(value?.name) ?? clean(value?.code);
            const accept = (route, value) => {
                let payload = value;
                let wrapping = 0;
                for (; wrapping < 4 && object(payload?.data) && !payload.semesterId2studentGrades; wrapping++)
                    payload = payload.data;
                if (route === "semester") {
                    if (object(payload) && String(payload.id) === termId) {
                        observation.semester = pick(payload, ["id", "code", "nameZh", "name", "startDate", "endDate"]);
                    }
                } else if (route === "catalog") {
                    if (!Array.isArray(payload?.lessons) || payload.lessons.length > 1000) return;
                    const rows = payload.lessons.flatMap(row => {
                        if (!object(row) || String(row.semester?.id) !== termId) return [];
                        const course = pick(row.course, ["nameZh", "code", "credits"]);
                        course.courseType = label(row.course?.courseType ?? row.courseType);
                        course.courseProperty = label(row.course?.courseProperty);
                        course.department = label(row.course?.mngtDepartment ?? row.openDepartment);
                        if (typeof row.course?.platformLink === "string")
                            course.online = row.course.platformLink.trim() !== "";
                        const nameZh = clean(row.nameZh);
                        const code = clean(row.code);
                        if (!(course.code || code) || !(course.nameZh || nameZh)) return [];
                        return [{ nameZh, code, course,
                            semester: { id: termId },
                            campus: pick(row.campus, ["nameZh", "name", "code"]),
                            compulsorys: label(row.compulsorys),
                            examMode: label(row.examMode),
                            teacherAssignmentStr: clean(row.teacherAssignmentStr),
                            scheduleStartWeek: clean(row.scheduleStartWeek),
                            hasScheduleStartWeek: Object.hasOwn(row, "scheduleStartWeek"),
                        }];
                    });
                    if (!rows.length) return;
                    const codeOf = row => String(row.course?.code ?? row.code).toUpperCase();
                    const groups = new Map();
                    for (const row of rows) {
                        const code = codeOf(row);
                        if (!groups.has(code)) groups.set(code, []);
                        groups.get(code).push(row);
                    }
                    const known = Object.fromEntries(observation.lessons.map(row => [codeOf(row), row]));
                    const merged = (old, current) => ({ ...old, ...Object.fromEntries(
                        Object.entries(current).filter(([, value]) => value !== null && value !== undefined)) });
                    observation.lessons = [
                        ...observation.lessons.filter(row => !groups.has(codeOf(row))),
                        ...rows.map(row => {
                            const old = known[codeOf(row)];
                            if (!old || groups.get(codeOf(row)).length !== 1) return row;
                            const item = { ...merged(old, row), course: merged(old.course, row.course),
                                campus: merged(old.campus, row.campus) };
                            if (row.hasScheduleStartWeek) item.scheduleStartWeek = row.scheduleStartWeek;
                            else item.hasScheduleStartWeek = old.hasScheduleStartWeek;
                            return item;
                        }),
                    ].slice(0, 1000);
                    observation.receivedAt = Date.now();
                } else if (route === "schedule") {
                    const rows = payload?.studentTableVm?.activities ?? payload?.activities;
                    if (!Array.isArray(rows) || rows.length > 1500) return;
                    if (rows.length < (observation.payload?.activities.length ?? 0)) return;
                    observation.receivedAt = Date.now();
                    observation.payload = { activities: rows.map(row => {
                        if (!object(row)) return null;
                        const activity = pick(row, ["courseName", "courseCode", "weekday", "startUnit", "endUnit",
                            "campus", "building", "room", "credits", "lessonId", "classId", "lessonCode", "className",
                            "teachingClassCode", "teachingClassId", "teachingClassName"]);
                        for (const key of ["building", "room"]) {
                            if (object(row[key])) {
                                activity[key] = ["nameZh", "name", "fullName", "code"]
                                    .map(field => clean(row[key][field])).find(Boolean) ?? null;
                            }
                        }
                        activity.campus = uniqueCampus([
                            row.campus, row.campusName, row.campusNameZh,
                            row.room?.campus, row.building?.campus
                        ]);
                        activity.weekIndexes = Array.isArray(row.weekIndexes)
                            ? row.weekIndexes.slice(0, 100).map(value => clean(value))
                            : clean(row.weekIndexes);
                        activity.teachers = Array.isArray(row.teachers)
                            ? row.teachers.slice(0, 30).map(teacher => object(teacher)
                                ? Object.fromEntries(["name", "nameZh", "teacherName", "teacherNameZh"]
                                    .map(key => [key, typeof teacher[key] === "string" ? clean(teacher[key]) : null])) : clean(teacher))
                            : object(row.teachers) ? ["nameZh", "name", "teacherName", "teacherNameZh"]
                                .map(key => row.teachers[key]).find(value => typeof value === "string" && clean(value)) ?? null
                            : clean(row.teachers);
                        return activity;
                    }) };
                } else {
                    const groups = payload?.semesterId2studentGrades;
                    if (!object(groups)) {
                        observation.shape ??= "unknown_json";
                        return;
                    }
                    const scope = route.slice("grades:".length);
                    const entries = termId === null
                        ? (scope && Object.prototype.hasOwnProperty.call(groups, scope) ? [[scope, groups[scope]]] :
                            scope ? [] : Object.entries(groups)) :
                        Object.prototype.hasOwnProperty.call(groups, termId) ? [[termId, groups[termId]]] :
                        scope === termId && Object.keys(groups).length === 0 ? [[termId, []]] : [];
                    if (!entries.length && (termId !== null || scope)) {
                        if (Object.keys(groups).length !== 0) observation.shape ??= "unexpected_group";
                        return;
                    }
                    // A late single-term response must not replace a wider result already observed.
                    if (termId === null && observation.scope === "" && scope &&
                        !window[Symbol.for("StudyFlow.manualGrades")]) return;
                    const accepted = [];
                    let skipped = 0;
                    for (const [term, rows] of entries) {
                        if (!Array.isArray(rows) || rows.length > 1000) { skipped++; continue; }
                        const records = [];
                        for (const row of rows) {
                            if (!object(row)) { skipped++; continue; }
                            const gaGrade = clean(row.gaGrade ?? row.grade ?? row.gradeText);
                            if (row.published === false || /未发布|未出|待发布|未录入/.test(String(gaGrade))) continue;
                            const course = pick(row.course, ["id", "code", "nameZh", "name", "credits"]);
                            const lessonNameZh = clean(row.lessonNameZh);
                            const gradeDetail = clean(row.gradeDetail, 6000);
                            if (!(course.nameZh || course.name || lessonNameZh) ||
                                (gaGrade == null && gradeDetail == null)) {
                                skipped++; continue;
                            }
                            records.push({ course, lessonNameZh, published: true, gaGrade,
                                gp: clean(row.gp), gradeDetail,
                                semesterId: clean(row.semester?.id ?? row.semesterId),
                                semesterName: clean(row.semester?.nameZh ?? row.semesterName),
                                countsTowardGpa: typeof row.countsTowardGpa === "boolean" ? row.countsTowardGpa : null,
                                recordId: clean(row.id), lessonId: clean(row.lessonId ?? row.lesson?.id) });
                        }
                        accepted.push([term, records]);
                    }
                    observation.payload = { semesterId2studentGrades: Object.fromEntries(accepted) };
                    observation.skipped = skipped;
                    observation.scope = scope;
                    observation.shape = wrapping ? "wrapped_groups" : "groups";
                }
            };
            const acceptText = (route, raw) => {
                if (typeof raw !== "string" || raw.length > 2 * 1024 * 1024) {
                    if (kind === "grades") observation.shape ??= "response_limit";
                    return;
                }
                try { accept(route, JSON.parse(raw)); }
                catch (error) {
                    if (kind === "grades") observation.shape ??= "unknown_json";
                    else throw error;
                }
            };
            const pageFetch = window.fetch;
            window.fetch = function (resource, options) {
                const method = String(options?.method ?? resource?.method ?? "GET").toUpperCase();
                const candidate = routeFor(resource?.url ?? resource);
                const route = method === "GET" || method === "POST" && candidate === "catalog" ? candidate : null;
                const request = pageFetch.apply(this, arguments);
                if (route) {
                    observation.pending++;
                    observation.requests++;
                    request.then(async response => {
                        const matched = inspect(route, response.url, response.status);
                        const length = Number(response.headers.get("Content-Length"));
                        if (matched && !(length > 2 * 1024 * 1024))
                            acceptText(matched, await response.clone().text());
                    }).catch(() => {}).finally(() => { observation.pending--; });
                }
                return request;
            };
            const pageOpen = XMLHttpRequest.prototype.open;
            XMLHttpRequest.prototype.open = function (method, url) {
                const opened = pageOpen.apply(this, arguments);
                const verb = String(method).toUpperCase();
                const candidate = routeFor(url);
                const route = verb === "GET" || verb === "POST" && candidate === "catalog" ? candidate : null;
                if (route) {
                    this.addEventListener("loadstart", () => {
                        observation.pending++;
                        observation.requests++;
                    }, { once: true });
                    this.addEventListener("loadend", () => {
                        observation.pending = Math.max(0, observation.pending - 1);
                        try {
                            const matched = inspect(route, this.responseURL, this.status);
                            if (matched && this.responseType === "json") accept(matched, this.response);
                            if (matched && (!this.responseType || this.responseType === "text"))
                                acceptText(matched, this.responseText);
                        } catch { /* The official page handles its own request. */ }
                    }, { once: true });
                }
                return opened;
            };
            observation.diagnostics = () => ({
                installed: true,
                mode: kind === "grades" ? window[Symbol.for("StudyFlow.androidGradeInstall")] ?? null : null,
                requests: observation.requests,
                responses: observation.responses,
                early: window.performance?.getEntriesByType("resource").filter(entry =>
                    ["fetch", "xmlhttprequest"].includes(entry.initiatorType) &&
                    entry.responseEnd > 0 && entry.responseEnd <= observation.installedAt &&
                    routeFor(entry.name)).length ?? 0,
                recognized: observation.payload !== null
            });
            return observation;
        };
        const observed = getObservation();
        if (observed.termId !== termId || observed.kind !== kind) return { status: "term_unavailable" };
        if (observing) return { status: "observer_ready" };
        const trace = kind === "grades" ? { gradeTrace: observed.diagnostics() }
            : { scheduleTrace: observed.diagnostics() };
        if (observed.restricted) return {
            status: "restricted", reason: "response_http", code: observed.restricted, phase: "business", ...trace
        };
        if (observed.expired) return { status: "unauthenticated", ...trace };
        if (kind === "schedule") {
            const activities = observed.payload?.activities;
            const lessons = observed.lessons;
            if (!activities && !lessons.length)
                return { status: observed.pending ? "loading" : "awaiting_data", ...trace };
            const ready = activities?.length && lessons.length;
            if (!ready && Date.now() - observed.receivedAt < 1000)
                return { status: "loading", ...trace };
            return { status: activities?.length || lessons.length ? "ok" : "empty",
                structured: { ...(activities ? { activities } : {}), ...(lessons.length ? { lessons } : {}) },
                semester: observed.semester, count: lessons.length || activities?.length || 0,
                source: "official_page_response", ...trace };
        }
        const rows = observed.payload && Object.values(observed.payload.semesterId2studentGrades).flat();
        if (!rows || kind === "grades" && observed.pending)
            return { status: observed.pending ? "loading" : "awaiting_data", shape: observed.shape, ...trace };
        return { status: rows.length ? "ok" : observed.skipped ? "parse_error" : "empty",
            structured: observed.payload, semester: observed.semester, skipped: observed.skipped,
            count: rows.length, source: "official_page_response", ...trace,
            ...(kind === "grades" ? { observedScope: observed.scope, shape: observed.shape } : {}) };
    }
    const semester = doc => {
        const options = [...doc.querySelectorAll("select")].filter(shown)
            .flatMap(select => [...select.selectedOptions])
            .map(option => text(option.textContent))
            .filter(label => /20\d{2}\s*[-—~至/]\s*20\d{2}|20\d{2}年?[春秋夏冬]|第[一二三四12]学期/.test(label));
        return new Set(options).size === 1 ? short(options[0]) : null;
    };
    function weeks(label) {
        const tokens = label.replace(/[第周次\s（()）单双]/g, "").split(/[,，、]/);
        const parity = label.includes("单") ? "odd" : label.includes("双") ? "even" : null;
        const values = new Set();
        for (const token of tokens) {
            const parts = /^(\d{1,2})(?:[-~～—至](\d{1,2}))?$/.exec(token);
            if (!parts) return { weeks: null, weekParity: parity };
            const start = Number(parts[1]);
            const end = Number(parts[2] || parts[1]);
            if (start < 1 || end > 54 || start > end) return { weeks: null, weekParity: parity };
            for (let week = start; week <= end; week++) {
                if (!parity || week % 2 === (parity === "odd" ? 1 : 0)) values.add(week);
            }
        }
        return { weeks: [...values].sort((a, b) => a - b), weekParity: parity };
    }

    const documents = [document];
    for (let index = 0; index < documents.length && index < 12; index++) {
        for (const frame of documents[index].querySelectorAll("iframe")) {
            if (!shown(frame)) continue;
            try {
                const child = frame.contentDocument;
                if (child && trusted(child.location) && documents.length < 12) documents.push(child);
            } catch { /* 忽略外站框架。 */ }
        }
    }
    const hasLogin = documents.some(doc => [...doc.querySelectorAll('input[type="password"]')].some(shown));
    if (hasLogin) return failure("unauthenticated", "请在学校官方认证页恢复会话。");
    const restriction = /^(?:(?:403|412|429)\s*[:：-]?\s*)?(?:访问受限|请求过于频繁|Precondition Failed|Too Many Requests)(?:$|[\s：:。.!！])/i;
    if (documents.some(doc => [doc.title, doc.querySelector("h1")?.innerText, doc.body?.innerText]
        .some(value => restriction.test((value ?? "").trim().slice(0, 200)))))
        return { status: "restricted", reason: "page", phase: "business" };

    const isEmpty = value => /^(?:暂无(?:数据|记录|(?:已发布)?成绩|考试|考试安排|课程|排课信息)|无(?:数据|记录|成绩|考试|考试安排)|没有(?:查询到|找到)?(?:数据|记录|考试安排|课程成绩)|未(?:查询|查找)到(?:相关)?(?:数据|记录|考试安排|课程成绩)|查询结果为空|No (?:data|records)(?: available)?)[。！!]?$/i.test(value);
    const emptyIn = element => [element, ...element.querySelectorAll("td,.empty,.no-data,.dataTables_empty,[role=status]")]
        .some(node => isEmpty(read(node)));
    const paginated = doc => [...doc.querySelectorAll(".pagination,.paginate_button,.pager,[aria-label*=分页]")]
        .some(node => shown(node));
    const outcome = (records, doc, root, invalid = 0) => {
        const pagination = paginated(doc);
        if (invalid || records.length > 1500)
            return failure("parse_error", "存在无法确认结构的记录。本次结果无法作为快照。");
        if (!records.length && !emptyIn(root)) return failure("unrecognized_page", "尚未识别结果。请在官方页面选择学期或完成查询后再按一次按钮。");
        if (!records.length && pagination) return failure("incomplete", "当前页显示为空，页面仍提供分页信息。");
        return {
            status: records.length ? "ok" : "empty",
            count: records.length,
            records,
            scope: semester(doc),
            complete: false,
            reason: pagination ? "已读取可见页，页面包含分页。" : "已读取可见结果。覆盖范围有待现场核对。"
        };
    };

    // Campus names only. Numeric identifiers have no verified local mapping.
    function uniqueCampus(values) {
        const campuses = new Set();
        for (const value of values) {
            const label = typeof value === "string" ? value :
                value?.nameZh ?? value?.name ?? value?.campusName;
            if (typeof label !== "string") continue;
            for (const match of label.matchAll(/长安校区|友谊校区|太仓校区/g))
                campuses.add(match[0]);
            const plain = /^(?:campus:)?(长安|友谊|太仓)$/.exec(label.trim());
            if (plain) campuses.add(plain[1] + "校区");
        }
        return campuses.size === 1 ? [...campuses][0] : null;
    }

    function schedule(doc) {
        const table = [...doc.querySelectorAll("table.courseTable")].find(shown);
        if (!table) return null;
        const selected = [...doc.querySelectorAll("select")].filter(shown)
            .flatMap(select => [...select.selectedOptions])
            .filter(option => /^\d{1,12}$/.test(option.value) &&
                /20\d{2}.*20\d{2}|第[一二三四12]学期/.test(option.textContent));
        const ids = [...new Set(selected.map(option => option.value))];
        const termId = ids.length === 1 ? ids[0] : null;
        const semesterScript = [...doc.scripts].map(script => script.textContent)
            .map(script => script.match(/(?:var|const|let)\s+semesters\s*=\s*JSON\.parse\(\s*(?:'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")\s*\)/)?.[0])
            .find(value => value && value.length <= 200000);
        const term = semester(doc);
        const records = [];
        let invalid = 0;
        for (const cell of table.querySelectorAll("td.td-content")) {
            if (!shown(cell)) continue;
            const day = Number([...cell.classList].find(value => /^[1-7]$/.test(value)));
            const names = [...cell.querySelectorAll(".course-name")].filter(shown);
            const labelRange = (name, next) => {
                const range = doc.createRange();
                range.setStartAfter(name);
                if (next) range.setEndBefore(next);
                else range.setEnd(cell, cell.childNodes.length);
                return text(range.toString());
            };
            for (const [index, element] of names.entries()) {
                const name = short(read(element));
                if (!name || !day) { invalid++; continue; }
                const details = labelRange(element, names[index + 1]);
                const positions = [...details.matchAll(/([0-9,，、~～—\-至 ]{1,44})周(?:\s*([单双])\s*周?)?[)）\s]*[(（\s]*第?\s*(\d{1,2})(?:\s*[-~～—至]\s*(\d{1,2}))?\s*节/g)];
                const courseCode = short(details.match(/\b[A-Z][A-Za-z0-9]*\d[A-Za-z0-9]*\.\d+\b/)?.[0]);
                const campuses = [...details.matchAll(/友谊校区|长安校区|太仓校区/g)];
                const teacher = details.match(/(?:任课教师|授课教师|教师)\s*[：:]\s*([^\d()（）]{1,64})/);
                const campus = uniqueCampus([details, element.getAttribute("data-campus")]);
                const marker = campus && campuses.filter(match => match[0] === campus).at(-1);
                const roomLabel = details.match(/(?:上课地点|教室|地点)\s*[：:]\s*(.{1,180}?)(?=\s*(?:(?:任课教师|授课教师|教师|校区)\s*[：:]|[（(]?[\d,，、~～—\-至 ]{1,44}周)|$)/)?.[1];
                const roomToken = details.match(/(?:教[东東西南北][A-Za-zＡ-Ｚ]\s*[-－—]\s*\d{2,5}[A-Za-z]?)/)?.[0];
                const campusTail = marker ? details.slice(marker.index + marker[0].length)
                    .split(/(?:任课教师|授课教师|教师|校区)\s*[：:]|[（(]?[\d,，、~～—\-至 ]{1,44}周/, 1)[0].trim() : null;
                const classroom = element.getAttribute("data-classroom") || roomLabel || campusTail || roomToken;
                const baseRecord = {
                    semester: term, courseCode, courseName: name,
                    teachers: teacher ? teacher[1].trim().split(/[、，,]/).map(text).filter(Boolean) : null,
                    credits: null, weekday: day, campus: short(campus), classroom: short(classroom)
                };
                if (!positions.length) {
                    records.push({ ...baseRecord, startPeriod: null, endPeriod: null, weeks: null, weekParity: null, weekText: null });
                    continue;
                }
                for (const part of positions) {
                    const label = part[1].trim() + "周" + (part[2] || "");
                    const startPeriod = Number(part[3]);
                    const endPeriod = Number(part[4] || part[3]);
                    if (startPeriod < 1 || endPeriod < startPeriod || endPeriod > 30) { invalid++; continue; }
                    records.push({ ...baseRecord, startPeriod, endPeriod, ...weeks(label), weekText: label });
                }
            }
        }
        return { ...outcome(records, doc, table, invalid), termId, semesterScript };
    }

    const cleanLabel = value => text(value).replace(/[\s:：]/g, "");
    const labels = {
        courseName: /^(?:课程(?:中文)?名称|课程名|课程|科目)$/,
        courseCode: /^(?:课程代码|课程编号|课程号)$/,
        semester: /^(?:学期|所属学期|开课学期)$/,
        credits: /^学分$/,
        rawGrade: /^(?:最终成绩|总评成绩|成绩|总成绩|总评)$/,
        officialGradePoint: /^(?:绩点|课程绩点)$/,
        courseCategory: /^(?:课程性质|课程类别|课程属性)$/,
        gradeStatus: /^(?:成绩状态|成绩标记)$/,
        attemptType: /^(?:修读类型|修读性质|成绩类型|考试性质)$/,
        examDate: /^(?:考试日期|日期)$/,
        time: /^(?:考试时间|时间|考试日期及时间)$/,
        startTime: /^(?:开始时间|考试开始时间)$/,
        endTime: /^(?:结束时间|考试结束时间)$/,
        location: /^(?:考试地点|考点|地点)$/,
        examCampus: /^(?:考试校区|校区)$/,
        examBuilding: /^(?:考试楼栋|楼栋|教学楼)$/,
        examRoom: /^(?:考场|考场名称|考试教室|教室)$/,
        seatNumber: /^(?:座位号|座位)$/,
        examType: /^(?:考试类型|考试类别|考试性质)$/,
        notes: /^(?:备注|说明|考试说明)$/
    };
    function columns(table) {
        const header = table.tHead?.rows[table.tHead.rows.length - 1] || table.rows[0];
        if (!header || !header.querySelector("th")) return {};
        const words = [...header.cells].map(cell => cleanLabel(read(cell)));
        return Object.fromEntries(Object.entries(labels).map(([key, expression]) => [key, words.findIndex(word => expression.test(word))]));
    }
    function rows(table) {
        return [...table.rows].filter(row => shown(row) && row.cells.length &&
            [...row.cells].some(cell => cell.tagName === "TD"));
    }
    function grades(doc) {
        const records = [];
        let invalid = 0;
        let recognized = null;
        for (const table of [...doc.querySelectorAll("table")].filter(shown)) {
            const fields = columns(table);
            if (!(fields.courseName >= 0 && fields.rawGrade >= 0)) continue;
            recognized ??= table;
            for (const row of rows(table)) {
                if (row.cells.length === 1 && emptyIn(row)) continue;
                const value = key => short(read(row.cells[fields[key]]));
                const courseName = short(one(row, ".course-name")) || value("courseName");
                const rawGrade = value("rawGrade");
                const gradeStatus = value("gradeStatus");
                if (!courseName || (!rawGrade && !gradeStatus)) { invalid++; continue; }
                const type = value("attemptType");
                records.push({
                    semester: value("semester"), courseCode: value("courseCode"), courseName,
                    credits: number(value("credits")), rawGrade, numericGrade: number(rawGrade),
                    officialGradePoint: number(value("officialGradePoint")), courseCategory: value("courseCategory"),
                    gradeStatus, attemptType: type, retake: type?.includes("重修") ? true : null,
                    makeupExam: type?.includes("补考") ? true : null
                });
            }
        }
        if (!recognized) return null;
        if (records.length && (invalid || paginated(doc))) {
            return { status: "partial", records, invalid: invalid + Number(paginated(doc)) };
        }
        return outcome(records, doc, recognized, invalid);
    }
    function exams(doc) {
        const table = [...doc.querySelectorAll("#exams")].find(shown);
        const trace = examDiagnostics ? {
            visibleTables: [...doc.querySelectorAll("table")].filter(shown).length,
            examTable: table?.tagName === "TABLE", columns: {}, rows: [],
            structuredResponseObserved: false
        } : null;
        if (!table || table.tagName !== "TABLE")
            return trace ? { status: "unrecognized_page", examTrace: trace } : null;
        const fields = columns(table);
        if (trace) trace.columns = Object.fromEntries(Object.entries(fields)
            .filter(([field, index]) => index >= 0 &&
                ["examCampus", "examBuilding", "examRoom", "location", "time", "examDate"].includes(field)));
        const records = [];
        let invalid = 0;
        const examRows = rows(table);
        // Only the entire, visible, server-rendered examination table can
        // establish absence. A filtered or paginated view is additive only.
        // The official "unfinished" table keeps previous exams as hidden rows.
        // Prove every omitted row belongs to a past school day before using
        // absence as evidence. Unknown structures and same-day rows fail closed.
        const pastExam = row => {
            if (shown(row) || !row.classList?.contains("finished") || row.classList.contains("unfinished") || row.cells.length !== 3) return false;
            const times = row.querySelectorAll(".time");
            if (times.length !== 1) return false;
            const value = text(times[0].textContent);
            const dates = value.match(/\d{4}-\d{2}-\d{2}/g) || [];
            const clocks = value.match(/(?:[01]?\d|2[0-3]):[0-5]\d/g) || [];
            if (dates.length !== 1 || clocks.length !== 2 ||
                !/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}[-~～—–至]\d{2}:\d{2}$/.test(value) ||
                clocks[1] <= clocks[0]) return false;
            const day = Date.parse(dates[0] + "T00:00:00Z");
            return Number.isFinite(day) && new Date(day).toISOString().slice(0, 10) === dates[0] &&
                day + (24 - 8) * 3600000 <= Date.now();
        };
        const fullTable = doc.readyState === "complete" &&
            !table.closest('[aria-busy=true]') && !paginated(doc) &&
            doc.querySelectorAll("#exams").length === 1 && table.tBodies.length > 0 &&
            [...table.tBodies].every(body => [...body.rows].every(r => examRows.includes(r) || pastExam(r))) &&
            ![...doc.querySelectorAll('input[type=search],input[name*=filter]')].some(el => el.value?.trim());
        const recognizedColumns = fields.courseName >= 0 &&
            (fields.time >= 0 || fields.examDate >= 0 || fields.startTime >= 0);
        const unfinishedEmpty = value => /^暂无["“「『]?未结束["”」』]?的考试安排[。！!]?$/i.test(value);
        const officialUnfinishedEmpty = examRows.length === 1 && examRows[0].cells.length === 1 &&
            unfinishedEmpty(read(examRows[0]));
        const readyEmptyTable = doc.readyState === "complete" &&
            !table.closest('[aria-busy=true]') && !!table.tBodies.length &&
            !paginated(doc) && (
                officialUnfinishedEmpty ||
                recognizedColumns && ![...table.tBodies].some(body => body.rows.length) ||
                examRows.length === 1 && examRows[0].cells.length === 1 &&
                (emptyIn(examRows[0]) ||
                  /^(?:当前学期)?(?:暂无|无|没有)(?:考试(?:安排)?(?:数据|信息|记录)?)[。！!]?$/i.test(read(examRows[0])))
            );
        if (readyEmptyTable)
            return { status: "empty", count: 0, records,
                ...(officialUnfinishedEmpty ? { emptyScope: "unfinished" } : {}),
                examComplete: fullTable && examRows.length === 1 &&
                    (officialUnfinishedEmpty || /^(?:当前学期)?(?:暂无|无|没有)考试安排(?:数据|信息|记录)?[。！!]?$/.test(read(examRows[0]))),
                ...(trace ? { examTrace: trace } : {}) };
        for (const row of examRows) {
            if (row.cells.length === 1 && emptyIn(row)) continue;
            const value = key => short(read(row.cells[fields[key]]));
            const nameCell = row.cells[1];
            const courseName = short(nameCell && one(nameCell, "strong, b, span:not(.tag-span)")) || value("courseName");
            const time = row.querySelector(".time");
            const timeText = read(time) || value("time") || "";
            const date = /\b\d{4}-\d{2}-\d{2}\b/;
            const hhmm = /\b(?:[01]?\d|2[0-3]):[0-5]\d\b/g;
            const times = timeText.match(hhmm) || [];
            // The official page can split the venue across adjacent spans.
            // Keep the complete visible exam cell; a first span can be only the campus.
            const timeCell = time?.closest("td");
            const timeOnly = read(time);
            const cellVenue = read(timeCell).replace(timeOnly, "")
                .replace(/座位(?:号)?\s*[：:]\s*[A-Za-z0-9-]{1,16}/g, "").trim();
            // The official exam card places three venue spans in a div immediately
            // after the time. Responsive CSS may hide individual address parts.
            const venueBlock = time?.nextElementSibling;
            const venueSpans = time?.parentElement === timeCell &&
                venueBlock?.localName === "div" && shown(venueBlock)
                ? [...venueBlock.children].filter(node => node.localName === "span") : [];
            const venueParts = venueSpans.length === 3
                ? venueSpans.map(node => short(node.textContent)) : [];
            const completeVenue = venueParts.length === 3 &&
                /校区$/.test(venueParts[0] || "") && venueParts.every(Boolean) &&
                !venueParts.some(part => /座位|尚未|待定/.test(part))
                ? venueParts.join(" ") : null;
            const structuredVenue = [value("examCampus"), value("examBuilding"),
                value("examRoom"), value("location")].filter(Boolean);
            const venuePieces = completeVenue ? [completeVenue] :
                [...structuredVenue, short(cellVenue)].filter(Boolean);
            const venue = venuePieces.filter((part, index) =>
                venuePieces.indexOf(part) === index &&
                !venuePieces.some(other => other !== part && other.split(" ").includes(part)));
            const seat = read(row).match(/座位号\s*[：:]\s*([A-Za-z0-9-]{1,16})(?:\s|$)/);
            const location = short(venue.join(" "));
            if (trace && trace.rows.length < 24) {
                trace.rows.push({
                    cells: [...row.cells].slice(0, 20).map(cell => ({
                        visible: shown(cell), text: !!read(cell),
                        childText: [...cell.children].slice(0, 24).filter(child => read(child)).length,
                        title: shown(cell) && !!cell.querySelector("[title]") || shown(cell) && cell.hasAttribute("title"),
                        aria: shown(cell) && !!cell.querySelector("[aria-label]") || shown(cell) && cell.hasAttribute("aria-label")
                    })),
                    timeCell: timeCell?.cellIndex ?? -1,
                    timeCellVenue: !!cellVenue,
                    completeVenueSpans: !!completeVenue,
                    campus: !!value("examCampus"), building: !!value("examBuilding"),
                    room: !!value("examRoom"), venueColumn: !!value("location"),
                    capturedLocation: !!location,
                    record: !courseName || times.length > 2 ? -1 : records.length
                });
            }
            if (!courseName || times.length > 2) { invalid++; continue; }
            records.push({
                semester: value("semester") || semester(doc), courseCode: value("courseCode"), courseName,
                examId: row.getAttribute?.("data-exam-arrange-id") || row.getAttribute?.("data-exam-id") || null,
                examDate: value("examDate")?.match(date)?.[0] || timeText.match(date)?.[0] || null,
                startTime: value("startTime")?.match(hhmm)?.[0] || times[0] || null,
                endTime: value("endTime")?.match(hhmm)?.[0] || times[1] || null,
                location,
                campus: value("examCampus"), building: value("examBuilding"), room: value("examRoom"),
                seatNumber: value("seatNumber") || seat?.[1] || null,
                examType: value("examType") || short(nameCell && one(nameCell, ".tag-span")),
                notes: value("notes")
            });
        }
        return { ...outcome(records, doc, table, invalid),
            examComplete: fullTable && !invalid && records.length > 0 &&
                records.length === examRows.length && examRows.every(row =>
                    row.classList?.contains("unfinished") || row.classList?.contains("finished")),
            ...(trace ? { examTrace: trace } : {}) };
    }
    const parse = { schedule, exams, grades }[kind];
    let missingExamTrace;
    for (const doc of documents) {
        const result = parse(doc);
        if (result && ["ok", "empty"].includes(result.status)) return result;
        if (result && result.status !== "unrecognized_page") return result;
        if (examDiagnostics && result?.examTrace) missingExamTrace ??= result;
    }
    if (missingExamTrace) return missingExamTrace;
    return failure("unrecognized_page", kind === "grades"
        ? "尚未读取本次成绩结果。请在官方成绩页切换学期或重新查询，结果显示后再读取。"
        : "尚未识别结果。请在官方页面选择学期或完成查询后再按一次按钮。");
}
