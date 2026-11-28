/*
 * plan_validate.c — 计划业务校验（不依赖 cJSON）：schema 版本、ID 唯一、依赖存在/自依赖/重复/循环、
 * 取值范围与枚举。
 *
 * 主要函数：ts_plan_validate。
 */


#include "plan.h"
#include "mem.h"

#include <stdio.h>
#include <string.h>
#include <math.h>

static int oom(char *err, size_t err_sz)
{
    snprintf(err, err_sz, "内存分配失败");
    return 1;
}

static size_t find_task(const TsPlan *p, const char *id)
{
    size_t i;
    if (p == NULL || id == NULL) return SIZE_MAX;
    for (i = 0; i < p->task_count; i++) {
        if (p->tasks[i].id != NULL && strcmp(p->tasks[i].id, id) == 0) return i;
    }
    return SIZE_MAX;
}

/* 空或全是空白字符（组名/ID 判空；不修改原字符串）。 */
static int blank_text(const char *s)
{
    if (s == NULL) return 1;
    while (*s != '\0') {
        if (*s != ' ' && *s != '\t' && *s != '\r' && *s != '\n') return 0;
        s++;
    }
    return 1;
}

static int group_id_used(const TsPlan *plan, size_t kept_count, const char *id)
{
    size_t i;
    if (id == NULL || id[0] == '\0') return 0;
    for (i = 0; i < kept_count && i < plan->group_count; i++) {
        if (plan->groups[i].id != NULL && strcmp(plan->groups[i].id, id) == 0) return 1;
    }
    return 0;
}

static int task_in_kept_groups(const TsPlan *plan, size_t kept_count, const char *task_id)
{
    size_t i, j;
    if (task_id == NULL) return 0;
    for (i = 0; i < kept_count && i < plan->group_count; i++) {
        for (j = 0; j < plan->groups[i].task_id_count; j++) {
            if (plan->groups[i].task_ids[j] != NULL &&
                strcmp(plan->groups[i].task_ids[j], task_id) == 0) {
                return 1;
            }
        }
    }
    return 0;
}

/* 生成一个未使用的候选组 id："G1"、"G2"…… */
static int assign_generated_group_id(TsPlan *plan, size_t kept_count, size_t index,
                                     char **out_id, char *err, size_t err_sz)
{
    size_t n;
    char buf[32];
    for (n = index + 1; n < index + 1000; n++) {
        snprintf(buf, sizeof(buf), "G%zu", n);
        if (!group_id_used(plan, kept_count, buf)) {
            *out_id = ts_strdup(buf);
            if (*out_id == NULL) return oom(err, err_sz);
            return 0;
        }
    }
    snprintf(err, err_sz, "无法生成唯一的候选组 id");
    return 1;
}

/* 释放一个候选组的所有成员（结构体本身由数组统一释放）。 */
static void ts_plan_groups_free_one(TsTaskGroupCandidate *g)
{
    size_t i;
    if (g == NULL) return;
    ts_free(g->id);
    ts_free(g->name);
    if (g->task_ids != NULL) {
        for (i = 0; i < g->task_id_count; i++) ts_free(g->task_ids[i]);
        ts_free(g->task_ids);
    }
    memset(g, 0, sizeof(*g));
}

int ts_plan_groups_normalize(TsPlan *plan, char *err, size_t err_sz)
{
    size_t g;
    size_t kept = 0;

    if (plan == NULL) return 0;
    for (g = 0; g < plan->group_count; g++) {
        TsTaskGroupCandidate *grp = &plan->groups[g];
        char **members = NULL;
        size_t member_count = 0;
        size_t m;

        /* 组名空白：丢弃整组（不猜名字）。 */
        if (blank_text(grp->name)) {
            ts_plan_groups_free_one(grp);
            continue;
        }
        /* 组 id：缺失/空白/重复时生成稳定候选 id（只在本次响应内有意义）。 */
        if (blank_text(grp->id) || group_id_used(plan, kept, grp->id)) {
            char *new_id = NULL;
            if (assign_generated_group_id(plan, kept, kept, &new_id, err, err_sz)) {
                return 1;
            }
            ts_free(grp->id);
            grp->id = new_id;
        }
        /* 成员：只保留存在且尚未归属其它组的任务引用（首个组优先）。 */
        if (grp->task_id_count > 0) {
            members = (char **)ts_calloc(grp->task_id_count, sizeof(char *));
            if (members == NULL) return oom(err, err_sz);
            for (m = 0; m < grp->task_id_count; m++) {
                const char *tid = grp->task_ids[m];
                size_t k;
                int duplicate = 0;
                if (blank_text(tid)) {
                    ts_free(grp->task_ids[m]);
                    grp->task_ids[m] = NULL;
                    continue;
                }
                if (find_task(plan, tid) == SIZE_MAX ||
                    task_in_kept_groups(plan, kept, tid)) {
                    ts_free(grp->task_ids[m]);
                    grp->task_ids[m] = NULL;
                    continue;
                }
                for (k = 0; k < member_count; k++) {
                    if (strcmp(members[k], tid) == 0) { duplicate = 1; break; }
                }
                if (duplicate) {
                    ts_free(grp->task_ids[m]);
                    grp->task_ids[m] = NULL;
                    continue;
                }
                members[member_count++] = grp->task_ids[m];
                grp->task_ids[m] = NULL;
            }
            ts_free(grp->task_ids);
            grp->task_ids = members;
            grp->task_id_count = member_count;
        }
        if (kept != g) {
            plan->groups[kept] = *grp;
            memset(grp, 0, sizeof(*grp));
        }
        kept++;
    }
    plan->group_count = kept;
    return 0;
}

/* 严格校验（不修改计划）：供提交前的本地校验使用。 */
static int validate_groups(const TsPlan *plan, char *err, size_t err_sz)
{
    size_t i, j, k;
    if (plan->group_count > (size_t)TS_MAX_TASK_GROUPS) {
        snprintf(err, err_sz, "候选组数量超过上限(%d)", TS_MAX_TASK_GROUPS);
        return 1;
    }
    for (i = 0; i < plan->group_count; i++) {
        const TsTaskGroupCandidate *g = &plan->groups[i];
        if (blank_text(g->id)) {
            snprintf(err, err_sz, "候选组 #%zu 缺少 id", i);
            return 1;
        }
        if (blank_text(g->name)) {
            snprintf(err, err_sz, "候选组 %s 缺少 name", g->id);
            return 1;
        }
        for (j = 0; j < i; j++) {
            if (plan->groups[j].id != NULL && strcmp(plan->groups[j].id, g->id) == 0) {
                snprintf(err, err_sz, "候选组 id 重复：%s", g->id);
                return 1;
            }
        }
        for (j = 0; j < g->task_id_count; j++) {
            const char *tid = g->task_ids[j];
            if (blank_text(tid)) {
                snprintf(err, err_sz, "候选组 %s 存在空的任务引用", g->id);
                return 1;
            }
            if (find_task(plan, tid) == SIZE_MAX) {
                snprintf(err, err_sz, "候选组 %s 引用的任务 %s 不存在", g->id, tid);
                return 1;
            }
            for (k = 0; k < j; k++) {
                if (strcmp(g->task_ids[k], tid) == 0) {
                    snprintf(err, err_sz, "候选组 %s 重复引用任务 %s", g->id, tid);
                    return 1;
                }
            }
            for (k = 0; k < i; k++) {
                size_t m;
                for (m = 0; m < plan->groups[k].task_id_count; m++) {
                    if (plan->groups[k].task_ids[m] != NULL &&
                        strcmp(plan->groups[k].task_ids[m], tid) == 0) {
                        snprintf(err, err_sz,
                                 "任务 %s 同时属于候选组 %s 和 %s",
                                 tid, plan->groups[k].id, g->id);
                        return 1;
                    }
                }
            }
        }
    }
    return 0;
}


/* Kahn 拓扑排序检测循环（字符串 ID 版）。 */
static int check_cycle(const TsPlan *plan, char *err, size_t err_sz)
{
    size_t n = plan->task_count;
    int *indeg;
    unsigned char *done;
    size_t i, j, k;
    size_t processed = 0;
    int changed;

    indeg = (int *)ts_calloc(n, sizeof(int));
    done = (unsigned char *)ts_calloc(n, 1);
    if (indeg == NULL || done == NULL) {
        ts_free(indeg);
        ts_free(done);
        return oom(err, err_sz);
    }
    for (i = 0; i < n; i++) {
        indeg[i] = (int)plan->tasks[i].depends_on_count;
    }

    do {
        changed = 0;
        for (i = 0; i < n; i++) {
            if (done[i] || indeg[i] != 0) continue;
            done[i] = 1;
            processed++;
            changed = 1;
            /* 所有依赖本任务的后继入度减一 */
            for (j = 0; j < n; j++) {
                if (done[j]) continue;
                for (k = 0; k < plan->tasks[j].depends_on_count; k++) {
                    if (strcmp(plan->tasks[j].depends_on[k], plan->tasks[i].id) == 0) {
                        indeg[j]--;
                    }
                }
            }
        }
    } while (changed);

    ts_free(indeg);
    ts_free(done);

    if (processed < n) {
        snprintf(err, err_sz, "检测到循环依赖（%zu/%zu 个任务无法进入拓扑序）",
                 n - processed, n);
        return 1;
    }
    return 0;
}

int ts_plan_validate(const TsPlan *plan, const TsConfig *cfg, char *err, size_t err_sz)
{
    size_t i, j, k;

    if (plan == NULL || cfg == NULL) {
        snprintf(err, err_sz, "计划或配置为空");
        return 1;
    }
    /*
     * 兼容策略：
     *   1.0 —— 旧协议，全部字段向后兼容（summary / previous_task_id / notes 允许缺失）；
     *   2.x —— 当前协议，新增 summary / previous_task_id / notes[]。
     * 其它版本一律拒绝，避免把未知结构当成已知结构解析。
     */
    {
        int legacy_ok = (plan->schema_major == 1 && plan->schema_minor == 0);
        int current_ok = (plan->schema_major == 2);
        if (!legacy_ok && !current_ok) {
            snprintf(err, err_sz,
                     "不支持的 schema_version（需要 1.0 或 2.x，得到 %d.%d）",
                     plan->schema_major, plan->schema_minor);
            return 1;
        }
    }
    if (plan->task_count == 0) {
        snprintf(err, err_sz, "任务列表为空");
        return 1;
    }
    if ((long)plan->task_count > cfg->max_tasks) {
        snprintf(err, err_sz, "任务数量超过上限(%ld)", cfg->max_tasks);
        return 1;
    }

    for (i = 0; i < plan->task_count; i++) {
        const TsTask *t = &plan->tasks[i];

        if (t->id == NULL || t->id[0] == '\0') {
            snprintf(err, err_sz, "任务 #%zu 缺少 id", i);
            return 1;
        }
        if (t->name == NULL || t->name[0] == '\0') {
            snprintf(err, err_sz, "任务 %s 缺少 name", t->id);
            return 1;
        }
        /* ID 唯一 */
        for (j = 0; j < i; j++) {
            if (plan->tasks[j].id != NULL && strcmp(plan->tasks[j].id, t->id) == 0) {
                snprintf(err, err_sz, "任务 ID 重复：%s", t->id);
                return 1;
            }
        }
        /* 紧迫性 / 影响力范围 */
        if (t->urgency < 1 || t->urgency > 5) {
            snprintf(err, err_sz, "任务 %s 的 urgency 必须在 1..5（得到 %d）",
                     t->id, t->urgency);
            return 1;
        }
        if (t->impact < 1 || t->impact > 5) {
            snprintf(err, err_sz, "任务 %s 的 impact 必须在 1..5（得到 %d）",
                     t->id, t->impact);
            return 1;
        }
        /* 工时：正数或未知（未知绝不当作 0） */
        if (t->has_estimated_hours) {
            if (!isfinite(t->estimated_hours) || t->estimated_hours <= 0.0) {
                snprintf(err, err_sz, "任务 %s 的 estimated_hours 必须为正数（得到 %g）",
                         t->id, t->estimated_hours);
                return 1;
            }
        }
        /* 步骤数量 */
        if ((long)t->steps_count > cfg->max_steps_per_task) {
            snprintf(err, err_sz, "任务 %s 的步骤数量超过上限(%ld)",
                     t->id, cfg->max_steps_per_task);
            return 1;
        }
        /* 外部条件枚举（防御性：本地编辑可能写入非法值） */
        for (k = 0; k < t->preconditions_count; k++) {
            int st = (int)t->preconditions[k].status;
            if (st < 0 || st > 2) {
                snprintf(err, err_sz, "任务 %s 的外部条件状态非法", t->id);
                return 1;
            }
        }
        /* 依赖：存在性、自依赖、重复依赖 */
        for (k = 0; k < t->depends_on_count; k++) {
            const char *dep = t->depends_on[k];
            if (dep == NULL || dep[0] == '\0') {
                snprintf(err, err_sz, "任务 %s 存在空的前置任务 ID", t->id);
                return 1;
            }
            if (strcmp(dep, t->id) == 0) {
                snprintf(err, err_sz, "任务 %s 不能依赖自身", t->id);
                return 1;
            }
            for (j = 0; j < k; j++) {
                if (strcmp(t->depends_on[j], dep) == 0) {
                    snprintf(err, err_sz, "任务 %s 重复依赖 %s", t->id, dep);
                    return 1;
                }
            }
            if (find_task(plan, dep) == SIZE_MAX) {
                snprintf(err, err_sz, "任务 %s 依赖的 %s 不存在", t->id, dep);
                return 1;
            }
        }
    }

    /* notes：类型、文本非空、任务引用必须存在 */
    if (plan->note_count > (size_t)TS_MAX_NOTES) {
        snprintf(err, err_sz, "notes 数量超过上限(%d)", TS_MAX_NOTES);
        return 1;
    }
    for (i = 0; i < plan->note_count; i++) {
        const TsNote *note = &plan->notes[i];
        int nk = (int)note->kind;
        if (nk != TS_NOTE_QUESTION && nk != TS_NOTE_BLOCKED && nk != TS_NOTE_ASSUMPTION) {
            snprintf(err, err_sz, "notes[%zu].kind 非法", i);
            return 1;
        }
        if (note->text == NULL || note->text[0] == '\0') {
            snprintf(err, err_sz, "notes[%zu].text 为空", i);
            return 1;
        }
        for (j = 0; j < note->task_ref_count; j++) {
            if (note->task_refs[j] == NULL || note->task_refs[j][0] == '\0') {
                snprintf(err, err_sz, "notes[%zu] 存在空的任务引用", i);
                return 1;
            }
            if (find_task(plan, note->task_refs[j]) == SIZE_MAX) {
                snprintf(err, err_sz, "notes[%zu] 引用的任务 %s 不存在",
                         i, note->task_refs[j]);
                return 1;
            }
        }
    }

    /* 0.5.1 分组候选：id/成员引用必须合法（解析路径已规范化；这里防御本地编辑） */
    if (validate_groups(plan, err, err_sz) != 0) {
        return 1;
    }

    /* 不擅自删除依赖边“修好”结果：发现循环直接报错 */
    return check_cycle(plan, err, err_sz);
}
