#ifndef TS_PLAN_H
#define TS_PLAN_H

/*
 * plan.h — 模型输出 JSON 的解析与计划业务校验声明。
 *
 * 主要函数：ts_plan_parse（解析成功后自动调用 ts_plan_validate）、ts_plan_validate。
 */
#include "types.h"
#include "config.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TS_MAX_STRING_BYTES      8000  /* 单个字符串字段字节上限 */
#define TS_MAX_PRECONDITIONS     64    /* 单任务外部条件数量上限 */
#define TS_MAX_ASSUMPTIONS       256
#define TS_MAX_QUESTIONS         256
#define TS_MAX_NOTES             256   /* schema 2.0：待确认/受阻/假设条目上限 */
#define TS_MAX_SOURCE_REFS       512   /* 单任务来源引用数量上限 */
/*
 * 0.5.1 分组协议：单次响应最多接受的大任务组候选数量。
 * 超出部分直接忽略（任务本身保留，仍可全部未分组）。
 */
#define TS_MAX_TASK_GROUPS       64

/*
 * 规范化模型/本地计划里的候选组（原地修改）：
 *   - 组名为空白 → 丢弃该组；
 *   - 组 id 缺失或重复 → 生成/改写成不冲突的 "G<n>"；
 *   - 成员引用不存在、重复、或同一任务出现在多个组 → 丢弃该引用（首个组优先）；
 *   - 空成员组保留（数据类型允许空组），由界面显示「暂无任务」。
 * 只丢弃非法引用，绝不以标题/顺序猜测归属；有效任务引用保持不变。
 * 成功返回 0；内存分配失败返回非 0 并写 err。
 */
int ts_plan_groups_normalize(TsPlan *plan, char *err, size_t err_sz);

/*
 * 解析模型输出 JSON 为 TsPlan。
 * 成功返回 0（plan 已填充）；失败返回非 0 并写 err。
 * 无论成败，调用方都应 ts_plan_free（parse 前请先 ts_plan_init，parse 内部会重新 init）。
 */
int ts_plan_parse(const char *json, size_t json_len, const TsConfig *cfg,
                  TsPlan *plan, char *err, size_t err_sz);

/*
 * 业务校验。成功返回 0，失败返回非 0 并写 err。
 * 本地编辑任务/依赖/评分/工时/条件后应再次调用。
 */
int ts_plan_validate(const TsPlan *plan, const TsConfig *cfg, char *err, size_t err_sz);

#ifdef __cplusplus
}
#endif

#endif /* TS_PLAN_H */
