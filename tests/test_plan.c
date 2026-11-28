/*
 * test_plan.c — plan.c 的**运行期**行为（真实 cJSON）。
 *
 * 重点覆盖校核报告发现 #2（P1）：
 *   早期实现把 depends_on / preconditions / steps 当成可选字段，
 *   缺失时默认成空数组，于是“模型没分析出来”和“确实没有依赖”无法区分，
 *   任务会被错误地判为可开始。修复后所有协议字段必须显式出现。
 *
 * 本文件用真实 cJSON 解析，因此可以真正验证运行期行为，
 * 而不是只做编译级检查（旧版 VERIFICATION.md 的空白点之一）。
 */

#include <stdio.h>
#include <string.h>

#include "../src/domain/plan/plan.h"
#include "../src/domain/plan/plan_local.h"
#include "../src/domain/analysis/prompt.h"
#include "../src/state/config.h"
#include "../src/util/mem.h"

static int g_fail = 0;
static int g_pass = 0;

#define CHECK(cond, msg) do {                                    \
    if (cond) { g_pass++; }                                      \
    else { printf("  [FAIL] %s\n", msg); g_fail++; }             \
} while (0)

/* 失败时同时打印实际收到的错误信息，便于定位。 */
#define CHECK_ERR(cond, msg, err) do {                           \
    if (cond) { g_pass++; }                                      \
    else { printf("  [FAIL] %s\n         错误信息：%s\n",         \
                  msg, (err) != NULL ? (err) : "(null)");        \
           g_fail++; }                                           \
} while (0)

/* 构造一行单任务 JSON，任务对象的内容由调用方给出。 */
static char *make_json(const char *task_body)
{
    size_t need = strlen(task_body) + 256;
    char *buf = (char *)malloc(need);
    if (buf == NULL) return NULL;
    snprintf(buf, need,
             "{\"schema_version\":\"1.0\",\"tasks\":[{\"id\":\"T1\",\"name\":\"任务一\",%s}]}",
             task_body);
    return buf;
}

/* 解析一段 JSON；返回 parse 的返回值，err 中带错误信息。 */
static int parse(const char *json, TsPlan *plan, char *err, size_t err_sz)
{
    TsConfig cfg;
    int rc;
    ts_config_init(&cfg);
    ts_plan_init(plan);
    rc = ts_plan_parse(json, strlen(json), &cfg, plan, err, err_sz);
    ts_config_free(&cfg);
    return rc;
}

/* ------------------------------------------------------------------ */
/* 必需字段清单：字段名 + 该字段的 JSON 成员文本（含键名）             */
/* ------------------------------------------------------------------ */

typedef struct FieldDef {
    const char *name;
    const char *member;
} FieldDef;

/*
 * 协议规定必须出现的字段。模板里每个成员都用同一段文本，
 * 便于“去掉其中一个字段”后重新拼出一份仍然合法的 JSON
 * （漏掉一个逗号会制造语法错误，从而把“字段缺失”误判成“JSON 非法”）。
 */
static const FieldDef kFields[] = {
    { "id",              "\"id\": \"T1\"" },
    { "name",            "\"name\": \"任务一\"" },
    { "depends_on",      "\"depends_on\": []" },
    { "preconditions",   "\"preconditions\": [{\"description\":\"已取得材料\",\"status\":\"met\"}]" },
    { "steps",           "\"steps\": [\"步骤一\"]" },
    { "urgency",         "\"urgency\": 3" },
    { "urgency_reason",  "\"urgency_reason\": \"一般\"" },
    { "impact",          "\"impact\": 4" },
    { "impact_reason",   "\"impact_reason\": \"影响后续\"" },
    { "estimated_hours", "\"estimated_hours\": 2.0" },
    { "estimate_reason", "\"estimate_reason\": \"经验估计\"" },
    { "deadline",        "\"deadline\": null" },
    { "source_refs",     "\"source_refs\": [\"文件1:段落1\"]" }
};

static const size_t kFieldCount = sizeof(kFields) / sizeof(kFields[0]);

/*
 * 构造任务对象 JSON：skip_name 为 NULL 时包含全部字段，
 * 否则跳过该字段（其余字段仍用合法的逗号分隔）。
 */
static char *make_task_json(const char *skip_name)
{
    size_t need = 64;
    char *buf;
    size_t i;
    size_t used = 0;
    int first = 1;

    for (i = 0; i < kFieldCount; i++) {
        if (skip_name != NULL && strcmp(kFields[i].name, skip_name) == 0) continue;
        need += strlen(kFields[i].member) + 4;
    }
    buf = (char *)malloc(need);
    if (buf == NULL) return NULL;
    buf[used++] = '{';
    for (i = 0; i < kFieldCount; i++) {
        size_t mlen;
        if (skip_name != NULL && strcmp(kFields[i].name, skip_name) == 0) continue;
        mlen = strlen(kFields[i].member);
        if (!first) {
            buf[used++] = ',';
            buf[used++] = ' ';
        }
        memcpy(buf + used, kFields[i].member, mlen);
        used += mlen;
        first = 0;
    }
    buf[used++] = '}';
    buf[used] = '\0';
    return buf;
}

/* ------------------------------------------------------------------ */

static void test_required_fields(void)
{
    size_t i;

    printf("== 必需字段缺失必须报错（修复 #2）==\n");

    for (i = 0; i < kFieldCount; i++) {
        const char *field = kFields[i].name;
        char *task = make_task_json(field);
        char *json = NULL;
        char err[512];
        TsPlan plan;
        int rc;
        char msg[160];

        if (task == NULL) { g_fail++; continue; }
        {
            size_t nn = strlen(task) + 128;
            json = (char *)malloc(nn);
            if (json != NULL) {
                snprintf(json, nn,
                         "{\"schema_version\":\"1.0\",\"tasks\":[%s]}", task);
            }
        }
        free(task);
        if (json == NULL) { g_fail++; continue; }

        err[0] = '\0';
        rc = parse(json, &plan, err, sizeof(err));
        ts_plan_free(&plan);
        free(json);

        snprintf(msg, sizeof(msg), "缺少 %s 时解析失败（不默认成空值）", field);
        CHECK_ERR(rc != 0, msg, err);
        snprintf(msg, sizeof(msg), "缺少 %s 时错误信息指出该字段", field);
        CHECK_ERR(strstr(err, field) != NULL, msg, err);
    }

    /* 顶层必需字段 */
    {
        char err[512];
        TsPlan plan;
        const char *no_schema = "{\"tasks\":[{\"id\":\"T1\",\"name\":\"n\"}]}";
        err[0] = '\0';
        CHECK(parse(no_schema, &plan, err, sizeof(err)) != 0, "缺少 schema_version 被拒绝");
        ts_plan_free(&plan);

        err[0] = '\0';
        CHECK(parse("{\"schema_version\":\"1.0\"}", &plan, err, sizeof(err)) != 0,
              "缺少 tasks 被拒绝");
        ts_plan_free(&plan);

        err[0] = '\0';
        CHECK(parse("{\"schema_version\":\"1.0\",\"tasks\":[]}", &plan, err, sizeof(err)) != 0,
              "tasks 为空数组被拒绝");
        ts_plan_free(&plan);
    }
}

static void test_explicit_empty_is_accepted(void)
{
    char err[512];
    TsPlan plan;
    char *json;
    const char *body =
        "\"depends_on\": [],"
        "\"preconditions\": [],"
        "\"steps\": [\"唯一一步\"],"
        "\"urgency\": 1,"
        "\"urgency_reason\": \"不急\","
        "\"impact\": 2,"
        "\"impact_reason\": \"中等\","
        "\"estimated_hours\": null,"
        "\"estimate_reason\": null,"
        "\"deadline\": null,"
        "\"source_refs\": []";

    printf("== 显式空值必须被接受（与缺失区分开）==\n");

    json = make_json(body);
    if (json == NULL) { g_fail++; return; }
    err[0] = '\0';
    CHECK(parse(json, &plan, err, sizeof(err)) == 0, "显式 [] 与 null 可正常解析");
    if (plan.task_count == 1) {
        CHECK(plan.tasks[0].depends_on_count == 0, "depends_on: [] 解析为 0 个依赖");
        CHECK(plan.tasks[0].preconditions_count == 0, "preconditions: [] 解析为 0 个条件");
        CHECK(plan.tasks[0].source_refs_count == 0, "source_refs: [] 解析为 0 个来源");
        CHECK(plan.tasks[0].steps_count == 1, "steps 正常解析");
        CHECK(plan.tasks[0].has_estimated_hours == 0,
              "estimated_hours: null 解析为“未知”，而不是 0");
        CHECK(plan.tasks[0].estimate_reason == NULL, "estimate_reason: null 解析为 NULL");
        CHECK(plan.tasks[0].deadline == NULL, "deadline: null 解析为 NULL");
        CHECK(plan.tasks[0].actual_status == TS_ACTUAL_TODO,
              "模型输出不得擅自标记任务为已完成");
    } else {
        printf("  [FAIL] 任务数量应为 1\n");
        g_fail++;
    }
    ts_plan_free(&plan);
    free(json);

    /* 空 steps 数组 + 显式空依赖：应被接受（业务校验另有规则） */
    {
        const char *body2 =
            "\"depends_on\": [],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1.5,"
            "\"estimate_reason\": \"c\",\"deadline\": \"2026-12-31\","
            "\"source_refs\": [\"文件1:段落2\"]";
        json = make_json(body2);
        if (json == NULL) { g_fail++; return; }
        err[0] = '\0';
        CHECK(parse(json, &plan, err, sizeof(err)) == 0, "空 steps 与空依赖仍可解析");
        ts_plan_free(&plan);
        free(json);
    }
}

static void test_type_and_range_rejection(void)
{
    char err[512];
    TsPlan plan;
    char *json;

    printf("== 类型与取值拒绝路径 ==\n");

    /* depends_on 不是数组 */
    {
        const char *bad =
            "\"depends_on\": \"T1\",\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "depends_on 非数组被拒绝");
        CHECK(strstr(err, "必须是数组") != NULL, "错误信息说明必须是数组");
        ts_plan_free(&plan); free(json);
    }

    /* depends_on 元素不是字符串 */
    {
        const char *bad =
            "\"depends_on\": [123],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "depends_on 元素非字符串被拒绝");
        ts_plan_free(&plan); free(json);
    }

    /* urgency 超出 1..5 */
    {
        const char *bad =
            "\"depends_on\": [],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 9,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "urgency=9 被业务校验拒绝");
        ts_plan_free(&plan); free(json);
    }

    /* urgency 不是整数 */
    {
        const char *bad =
            "\"depends_on\": [],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 2.5,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "urgency=2.5 被拒绝");
        CHECK(strstr(err, "整数") != NULL, "错误信息说明必须是整数");
        ts_plan_free(&plan); free(json);
    }

    /* estimated_hours 为负数 */
    {
        const char *bad =
            "\"depends_on\": [],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": -2,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "负工时被拒绝");
        ts_plan_free(&plan); free(json);
    }

    /* 外部条件 status 非法 */
    {
        const char *bad =
            "\"depends_on\": [],\"preconditions\": [{\"description\":\"x\",\"status\":\"maybe\"}],"
            "\"steps\": [],\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "非法 status 被拒绝");
        CHECK(strstr(err, "met/unmet/unknown") != NULL, "错误信息给出合法枚举");
        ts_plan_free(&plan); free(json);
    }

    /* 依赖指向不存在的任务 */
    {
        const char *bad =
            "\"depends_on\": [\"NOPE\"],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "缺失依赖被拒绝");
        ts_plan_free(&plan); free(json);
    }

    /* 自依赖 */
    {
        const char *bad =
            "\"depends_on\": [\"T1\"],\"preconditions\": [],\"steps\": [],"
            "\"urgency\": 3,\"urgency_reason\": \"a\",\"impact\": 3,"
            "\"impact_reason\": \"b\",\"estimated_hours\": 1,"
            "\"estimate_reason\": \"c\",\"deadline\": null,\"source_refs\": []";
        json = make_json(bad);
        err[0] = '\0';
        CHECK(json && parse(json, &plan, err, sizeof(err)) != 0, "自依赖被拒绝");
        ts_plan_free(&plan); free(json);
    }

    /* 非法 JSON */
    {
        char err2[512];
        TsPlan p2;
        err2[0] = '\0';
        CHECK(parse("{\"schema_version\":", &p2, err2, sizeof(err2)) != 0,
              "非法 JSON 被拒绝");
        CHECK(strstr(err2, "JSON") != NULL, "错误信息说明 JSON 解析失败");
        ts_plan_free(&p2);
    }

    /* 空正文 */
    {
        char err2[512];
        TsPlan p2;
        TsConfig cfg;
        err2[0] = '\0';
        ts_config_init(&cfg);
        ts_plan_init(&p2);
        CHECK(ts_plan_parse("", 0, &cfg, &p2, err2, sizeof(err2)) != 0, "空正文被拒绝");
        ts_plan_free(&p2);
        ts_config_free(&cfg);
    }
}

/* ------------------------------------------------------------------ */
/* 0.5.1 分组协议：候选组解析/规范化/序列化/校验                        */
/* ------------------------------------------------------------------ */

/* 两条任务：T1、T2；T2 依赖 T1。groups_json 由调用方给出（可为 NULL=旧响应）。 */
static char *make_group_json(const char *groups_field)
{
    size_t need = strlen(groups_field != NULL ? groups_field : "") + 2048;
    char *buf = (char *)malloc(need);
    if (buf == NULL) return NULL;
    snprintf(buf, need,
        "{\"schema_version\":\"2.0\",\"summary\":\"分组测试\",\"tasks\":["
        "{\"id\":\"T1\",\"previous_task_id\":null,\"name\":\"同名任务\","
        "\"depends_on\":[],\"preconditions\":[],\"steps\":[],"
        "\"urgency\":3,\"urgency_reason\":\"r\",\"impact\":3,\"impact_reason\":\"r\","
        "\"estimated_hours\":1.0,\"estimate_reason\":\"r\",\"deadline\":null,"
        "\"source_refs\":[\"文件1:段落1\"]},"
        "{\"id\":\"T2\",\"previous_task_id\":null,\"name\":\"同名任务\","
        "\"depends_on\":[\"T1\"],\"preconditions\":[],\"steps\":[],"
        "\"urgency\":3,\"urgency_reason\":\"r\",\"impact\":3,\"impact_reason\":\"r\","
        "\"estimated_hours\":null,\"estimate_reason\":null,\"deadline\":null,"
        "\"source_refs\":[]}"
        "]%s}",
        groups_field != NULL ? groups_field : "");
    return buf;
}

static void test_groups_protocol(void)
{
    char err[512];

    /* 1) 旧响应没有 groups：全部未分组，任务/依赖/校验不受影响。 */
    {
        TsPlan p;
        char *json = make_group_json(NULL);
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "groups 缺失的旧响应仍可解析（全部未分组）");
        CHECK(p.group_count == 0, "旧响应 group_count = 0");
        CHECK(p.task_count == 2, "旧响应任务数量不变");
        CHECK(p.tasks[1].depends_on_count == 1 &&
              strcmp(p.tasks[1].depends_on[0], "T1") == 0,
              "旧响应依赖关系不变");
        ts_plan_free(&p);
        free(json);
    }

    /* 2) 非数组 groups 按“无分组”兼容，不使整份计划失败。 */
    {
        TsPlan p;
        char *json = make_group_json(",\"groups\":\"not-an-array\"");
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "groups 类型非法时按无分组兼容，不丢弃有效任务");
        CHECK(p.group_count == 0, "非法 groups 不产生候选组");
        ts_plan_free(&p);
        free(json);
    }

    /* 3) 两个有效组（同名任务分属不同组，不按标题合并）。 */
    {
        TsPlan p;
        char *json = make_group_json(
            ",\"groups\":["
            "{\"id\":\"G1\",\"name\":\"准备阶段\",\"task_ids\":[\"T1\"]},"
            "{\"id\":\"G2\",\"name\":\"实施阶段\",\"task_ids\":[\"T2\"]}"
            "]");
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "有效 groups 解析成功");
        CHECK(p.group_count == 2, "两个候选组都被保留");
        CHECK(strcmp(p.groups[0].id, "G1") == 0 &&
              strcmp(p.groups[0].name, "准备阶段") == 0,
              "候选组 id/name 原样保留");
        CHECK(p.groups[0].task_id_count == 1 &&
              strcmp(p.groups[0].task_ids[0], "T1") == 0,
              "组 1 成员 T1");
        CHECK(p.groups[1].task_id_count == 1 &&
              strcmp(p.groups[1].task_ids[0], "T2") == 0,
              "组 2 成员 T2（同名任务未按标题合并）");
        /* 跨组依赖：T2 依赖 T1，仍保留在依赖字段里，不因分组改写。 */
        CHECK(p.tasks[1].depends_on_count == 1,
              "跨组依赖保留（依赖不随分组改写）");
        ts_plan_free(&p);
        free(json);
    }

    /* 4) 非法引用/空组名/重复成员：丢弃非法引用，有效任务保持未分组。 */
    {
        TsPlan p;
        char *json = make_group_json(
            ",\"groups\":["
            "{\"id\":\"G1\",\"name\":\"准备\",\"task_ids\":[\"T1\",\"NOPE\",\"T1\"]},"
            "{\"id\":\"G1\",\"name\":\"重复组\",\"task_ids\":[\"T2\"]},"
            "{\"id\":\"G3\",\"name\":\"   \",\"task_ids\":[\"T1\"]},"
            "{\"id\":\"\",\"name\":\"空 id 组\",\"task_ids\":[\"T2\"]},"
            "\"bad-item\""
            "]");
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "含非法引用的 groups 仍可解析（任务不丢）");
        CHECK(p.task_count == 2, "含非法引用时任务数量不变");
        /* 组 1：只保留 T1；不存在/重复的引用被丢弃 */
        CHECK(p.group_count >= 1 && p.groups[0].task_id_count == 1 &&
              strcmp(p.groups[0].task_ids[0], "T1") == 0,
              "不存在/重复的成员引用被丢弃，有效成员保留");
        /* 空组名整组丢弃；空 id 组自动生成唯一 id */
        {
            size_t i;
            int saw_blank_name = 0;
            int saw_generated_id = 0;
            for (i = 0; i < p.group_count; i++) {
                if (p.groups[i].name != NULL && strcmp(p.groups[i].name, "   ") == 0) {
                    saw_blank_name = 1;
                }
                if (p.groups[i].id != NULL && strncmp(p.groups[i].id, "G", 1) == 0) {
                    saw_generated_id = 1;
                }
            }
            CHECK(!saw_blank_name, "空/空白组名被丢弃");
            CHECK(saw_generated_id, "缺失组 id 自动生成");
        }
        /* 一个任务最多属于一个组：T2 只出现在一个组的成员里 */
        {
            size_t i, j;
            int t2_groups = 0;
            for (i = 0; i < p.group_count; i++) {
                for (j = 0; j < p.groups[i].task_id_count; j++) {
                    if (strcmp(p.groups[i].task_ids[j], "T2") == 0) t2_groups++;
                }
            }
            CHECK(t2_groups <= 1, "同一任务最多出现在一个候选组");
        }
        ts_plan_free(&p);
        free(json);
    }

    /* 5) 空成员组保留（数据契约允许空组），用于界面显示「暂无任务」。 */
    {
        TsPlan p;
        char *json = make_group_json(",\"groups\":[{\"id\":\"G1\",\"name\":\"空组\"}]");
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "空成员组可解析");
        CHECK(p.group_count == 1 && p.groups[0].task_id_count == 0,
              "空成员组被保留");
        CHECK(p.task_count == 2, "空组不影响任务列表");
        ts_plan_free(&p);
        free(json);
    }

    /* 6) 本地计划 JSON 往返：groups 以 camel taskIds 输出/读回；旧本地计划无字段=空分组。 */
    {
        TsPlan p;
        char *json = make_group_json(
            ",\"groups\":[{\"id\":\"G1\",\"name\":\"准备阶段\",\"task_ids\":[\"T1\"]},"
            "{\"id\":\"G2\",\"name\":\"实施阶段\",\"task_ids\":[\"T2\"]}]");
        char *local = NULL;
        size_t local_len = 0;
        TsPlan back;
        TsConfig cfg;
        err[0] = '\0';
        CHECK(json != NULL && parse(json, &p, err, sizeof(err)) == 0,
              "往返测试：模型响应解析成功");
        CHECK(ts_local_plan_to_json(&p, &local, &local_len, err, sizeof(err)) == 0 &&
              local != NULL,
              "本地计划序列化成功");
        CHECK(local != NULL && strstr(local, "\"groups\"") != NULL &&
              strstr(local, "\"taskIds\"") != NULL &&
              strstr(local, "\"准备阶段\"") != NULL,
              "本地计划 JSON 含 groups/id/name/taskIds");
        ts_config_init(&cfg);
        err[0] = '\0';
        CHECK(local != NULL &&
              ts_local_plan_parse(local, local_len, &cfg, &back, err,
                                  sizeof(err)) == 0,
              "本地计划反解析成功");
        CHECK(back.group_count == 2, "本地计划往返后候选组数量一致");
        CHECK(back.group_count == 2 && back.groups[1].task_id_count == 1 &&
              strcmp(back.groups[1].task_ids[0], "T2") == 0,
              "本地计划往返后成员一致");
        ts_config_free(&cfg);
        ts_plan_free(&back);
        ts_plan_free(&p);
        ts_free(local);
        free(json);
    }

    /* 7) 严格校验（防御本地编辑/外部构造）：悬空引用 / 重复归属被拒绝。 */
    {
        TsConfig cfg;
        TsPlan p;
        ts_config_init(&cfg);
        ts_plan_init(&p);
        p.schema_major = 2;
        p.schema_minor = 0;
        p.task_count = 2;
        p.tasks = (TsTask *)ts_calloc(2, sizeof(TsTask));
        CHECK(p.tasks != NULL, "构造测试任务数组");
        if (p.tasks != NULL) {
            size_t i;
            for (i = 0; i < 2; i++) {
                char idbuf[8];
                snprintf(idbuf, sizeof(idbuf), "T%zu", i + 1);
                p.tasks[i].id = ts_strdup(idbuf);
                p.tasks[i].name = ts_strdup("任务");
                p.tasks[i].urgency = 3;
                p.tasks[i].impact = 3;
                p.tasks[i].actual_status = TS_ACTUAL_TODO;
            }
            p.group_count = 1;
            p.groups = (TsTaskGroupCandidate *)ts_calloc(1, sizeof(TsTaskGroupCandidate));
            CHECK(p.groups != NULL, "构造候选组");
            if (p.groups != NULL) {
                p.groups[0].id = ts_strdup("G1");
                p.groups[0].name = ts_strdup("组一");
                p.groups[0].task_id_count = 2;
                p.groups[0].task_ids = (char **)ts_calloc(2, sizeof(char *));
                p.groups[0].task_ids[0] = ts_strdup("T1");
                p.groups[0].task_ids[1] = ts_strdup("MISSING"); /* 悬空引用 */
                err[0] = '\0';
                CHECK(ts_plan_validate(&p, &cfg, err, sizeof(err)) != 0,
                      "悬空成员引用被业务校验拒绝");
                CHECK(strstr(err, "不存在") != NULL,
                      "悬空引用错误信息说明任务不存在");
            }
        }
        ts_plan_free(&p);
        ts_config_free(&cfg);
    }

    /* 8) 系统提示词包含分组协议，且不要求模型生成执行签名。 */
    {
        char *system = ts_prompt_build_system();
        CHECK(system != NULL, "系统提示词可构造");
        CHECK(system != NULL && strstr(system, "\"groups\"") != NULL,
              "提示词包含 groups 字段");
        CHECK(system != NULL && strstr(system, "task_ids") != NULL,
              "提示词说明候选任务引用 task_ids");
        CHECK(system != NULL && strstr(system, "不是可执行任务") != NULL,
              "提示词明确组不是可执行任务");
        CHECK(system != NULL && strstr(system, "不要“分组1”") != NULL,
              "提示词禁止占位组名");
        ts_free(system);
    }
}

/* ------------------------------------------------------------------ */

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    printf("=== TaskScheduler JSON 解析测试（真实 cJSON）===\n\n");

    test_required_fields();
    test_explicit_empty_is_accepted();
    test_type_and_range_rejection();
    test_groups_protocol();

    printf("\n=== 结果：%s（通过 %d 项，失败 %d 项）===\n",
           g_fail == 0 ? "全部通过" : "存在失败", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
