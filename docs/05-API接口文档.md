# 05 · API 接口文档

> 依据当前后端代码（Spring Boot，17 个 Controller，约 107 个接口路径；2026-12-24 / V20）整理；2026-12-30 增补掌上服务 `LanController`（`/api/lan/**` 共 6 个接口），业务接口未改。运行时 Swagger UI：`/swagger-ui.html`，OpenAPI JSON：`/v3/api-docs`（公开路径）。所有接口前缀 `/api`（数据导出/待办/搜索等少数直接在路径中声明）。

## 1. 全局约定

### 1.1 鉴权与公开路径
- 登录后所有请求带请求头：`la-token: <accessToken>`（Sa-Token 内存会话，默认 7200s；`is-concurrent=true`、`is-share=false`）。
- 无需登录的公开路径：`POST /api/auth/login`、`POST /api/auth/local-login`、`POST /api/auth/register`、`POST /api/auth/reset-code`、`POST /api/auth/reset-password`、`GET /api/health`、`/v3/api-docs/**`、`/swagger-ui/**`、`/swagger-ui.html`、`/error`；2026-12-30 起另有 `/api/lan/**`（Sa-Token 放行，但由 LanAccessInterceptor 按来源控制：管理接口仅本机回环；非回环仅允许 `GET /api/health` 与配对路径 `POST /api/lan/pair`，详见 §15）。
- `local-login` 仅在 `learnassist.local-user.enabled=true`（dev / single profile）可用；多用户在线（prod）关闭。2026-12-30 起 `local-login` 只允许本机回环，带代理/隧道转发头（X-Forwarded-For / CF-Connecting-IP / X-Real-IP / Forwarded）的请求按非本机拒绝（20003）。
- 所有业务数据按 `user_id` 隔离：访问他人资源返回业务错误（`10002` 或 `20003`）。
- CORS 允许来源由 `learnassist.cors.allowed-origins` 配置；默认值已扩展为 `http://localhost,https://localhost,http://localhost:*,http://127.0.0.1:*`（覆盖 Capacitor WebView `http://localhost` / `https://localhost`）；线上通过 `LEARNASSIST_CORS_ALLOWED_ORIGINS` 配置同白名单。

### 1.2 统一响应体 `ApiResult<T>`
```json
{ "code": 0, "message": "ok", "data": {}, "traceId": null }
```
- `code=0` 成功；非 0 为业务错误码（HTTP 状态通常仍 200）。下载/CSV/SSE 接口除外（返回二进制流或 `text/event-stream`）。

### 1.3 错误码 `ErrorCode`

| 码 | 常量 | 含义 |
|---|---|---|
| 10001 | PARAM_INVALID | 参数不合法/缺少必填 |
| 10002 | NOT_FOUND | 资源不存在或无权访问 |
| 20001 | UNAUTHORIZED | 未登录/登录失效 |
| 20002 | TOKEN_EXPIRED | 登录过期 |
| 20003 | FORBIDDEN | 无权限/部署模式不允许 |
| 30001 | LLM_NOT_CONFIGURED | 未配置可用模型 |
| 30002 | DOC_PARSE_FAILED | 文档解析失败 |
| 30003 | INDEX_NOT_READY | 索引/向量未就绪 |
| 40001 | UPSTREAM_TIMEOUT | 上游模型超时/不可用 |
| 40002 | UPSTREAM_UNAUTHORIZED | 上游 Key 无效 |
| 40003 | UPSTREAM_INSUFFICIENT_BALANCE | 上游余额不足 |
| 40004 | UPSTREAM_RATE_LIMITED | 上游限流 |

### 1.4 命名、分页与时间
- JSON 字段 camelCase；时间 ISO-8601（OffsetDateTime）；角色/状态/题型枚举为大写字符串。
- 文档列表分页返回 `{ records, total, page, size }`；`size` 上限 100。
- 题型枚举：`SINGLE / MULTI / JUDGE / FILL / SHORT / ESSAY / ALGO`；帮助等级：`L1 / L2 / L3`（请求可用 `AUTO`）；思考等级：`AUTO / OFF / HIGH / MAX`。

### 1.5 SSE 流式协议（对话）
- 请求：`POST /api/conversations/{id}/messages/stream`，`Accept: text/event-stream`，body 同非流式发送接口；`SseEmitter` 超时 300s，前端默认 240s。
- 帧格式：`event:<name>\ndata:<payload>\n\n`。
- 事件：`delta`（文本增量）、`tool`（工具名）、`ai`（JSON：`phase`/`plan`/`action`）、`done`（ChatMessageVO JSON）、`error`（错误文本）。
- 回答被 `max_tokens` 截断（`finish_reason=length`）时后端自动继续生成并通过同一 `delta` 流追加，客户端无需特殊处理；仍不完整时答案末尾附提示。

---

## 2. 认证与账号 `/api/auth`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| POST | `/login` | `{username,password}` | `AuthResultVO{accessToken,refreshToken,expiresIn,user{id,username,email,initials,createdAt}}` | 账号密码登录；含登录失败限制（Caffeine） |
| POST | `/local-login` | 无 | 同上 | 本地免登录（dev/single）；多用户部署被拒 |
| POST | `/register` | `{username,email,password}` | AuthResultVO | 注册并登录 |
| POST | `/reset-code` | `{target}`（邮箱/账号） | `Map<String,Boolean>` | 发送重置验证码（进程内缓存） |
| POST | `/reset-password` | `{target,code,password}` | null | 校验验证码并重置密码 |
| GET | `/me` | — | AuthUserVO | 当前用户资料 |
| PUT | `/profile` | `{username?,email?}` | AuthUserVO | 修改资料 |
| POST | `/change-password` | `{oldPassword,newPassword}` | null | 修改密码 |
| POST | `/logout` | — | null | 注销当前会话 |

---

## 3. 文档与阅读器 `/api/documents`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/documents` | 查询：`query`/`keyword`（keyword 优先，按标题模糊）、`type`（PDF/PPTX/DOCX/MARKDOWN/IMAGE/AUDIO）、`status`（UPLOADING/PARSING/EMBEDDING/READY/FAILED）、`courseId`、`concept`（知识块概念精确词元）、`sort=updated|name|size`、`page=1`、`size=12` | `{records:DocumentVO[],total,page,size}` | 文档库分页筛选（条件可组合） |
| GET | `/api/documents/recent?limit=6` | `limit` | `DocumentVO[]` | 最近打开的文档 |
| POST | `/api/documents/{id}/favorite` | — | null | 收藏 |
| DELETE | `/api/documents/{id}/favorite` | — | null | 取消收藏 |
| GET | `/api/documents/favorites` | — | `DocumentVO[]` | 收藏列表 |
| GET | `/api/documents/{id}` | — | DocumentVO | 文档详情（状态/进度/页数/chunk 数/收藏等） |
| GET | `/api/documents/{id}/raw` | — | 文件二进制（`Resource`） | 原始文件（阅读器保真渲染） |
| GET | `/api/documents/{id}/content` | — | `{docId,title,pages:[{pageNo,title,blocks:[{kind:"paragraph",text,chunkId}]}],transcript?,durationMs?,images?}` | 阅读器文本块/锚点数据 |
| POST | `/api/documents/upload` | multipart：`file`（必填，≤100MB）、`courseId?`、`transcript?`（浏览器本地 ASR 预转写） | DocumentVO | 上传并异步解析；支持扩展名见 02 |
| POST | `/api/documents` | `{title}` | DocumentVO | 创建空白文档 |
| POST | `/api/documents/{id}/parse` | — | null | 重新解析（失败重试） |
| DELETE | `/api/documents/{id}` | — | null | 删除文档（级联 page/chunk/embedding/task 等） |

> `DocumentVO` 主要字段：`id,type,format,title,status,progress,pageCount,durationSec,sizeBytes,chunkCount,updatedAt,errorMessage,favorite`。

---

## 4. 对话 `/api/conversations`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/conversations` | — | `ConversationVO[]`：`{id,title,sourceDoc,updatedAt,group}` | 我的会话（按更新时间倒序） |
| POST | `/api/conversations` | `{title?,sourceDocumentId?}` | ConversationVO | 新建会话（当前实现使用 title） |
| GET | `/api/conversations/{id}/messages` | — | `ChatMessageVO[]` | 历史消息 |
| POST | `/api/conversations/{id}/messages` | SendMessageDTO：`{content,helpLevel?,presetId?,queryVector?:number[],endpointId?,modelKey?,thinkingLevel?}` | ChatMessageVO | 非流式发送（完整回答后返回） |
| POST | `/api/conversations/{id}/messages/stream` | 同上，`text/event-stream` | SSE 事件 | 流式发送（推荐） |
| POST | `/api/conversations/{id}/attach?documentId=` | query `documentId` | null | 把文档挂到会话（优先作为检索来源） |
| POST | `/api/conversations/{id}/hint` | — | ChatMessageVO | 针对上一问讨提示（强制 L2、不落用户消息、跳过预生成） |

**ChatMessageVO 字段**：`id,role,content,helpLevel,helpReason,citations:[{chunkId,docId,docTitle,anchor}],tokenIn,tokenOut,costEstimate,createdAt,optimizedPrompt,plan,toolTrace,artifacts:[{id,title,kind,format,messageId,createdAt}]`。

**SSE `ai` 事件 data**：
- `{"type":"phase","stage":"optimize|retrieve|plan|generate","label":"…"}`
- `{"type":"plan","plan":{"goal":"…","steps":[{"title":"…","detail":"…","tools":["…"]}]}}`
- `{"type":"action","name":"工具名","label":"中文标签","summary":"…","artifactIds":[...],"ok":true}`

---

## 5. 课程 `/api/courses`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/courses` | — | `Course[]`：`id,name,color,docCount,conversationCount,itemCount,questionReadyCount,dueCount,masteryAvg,createdAt` | 我的课程与统计 |
| POST | `/api/courses` | `{name,color?}` | 课程详情 Map | 新建课程（同用户重名唯一） |
| POST | `/api/courses/import` | `{name,color?}` | 课程详情 Map | 导入课程（当前实现=新建课程） |
| GET | `/api/courses/{id}` | — | `{...课程字段,documents:CourseDocRef[],conversations:CourseConvRef[],reviewItems:CourseReviewItemRef[],candidates?}` | 课程详情；reviewItems 含 `questionType` 等 |
| PUT | `/api/courses/{id}` | `{name?,color?}` | 课程详情 Map | 重命名/改色 |
| DELETE | `/api/courses/{id}` | — | null | 删除课程（只解除资料/对话/复习项归属） |
| POST | `/api/courses/{id}/documents` | `{documentId}` | 课程详情 Map | 文档加入课程资料组（已有复习项同步归入） |
| DELETE | `/api/courses/{id}/documents/{documentId}` | — | null | 移出资料（该资料在本课程的复习项置空课程） |
| POST | `/api/courses/{id}/conversations` | `{conversationId}` | 课程详情 Map | 对话加入对话组 |
| DELETE | `/api/courses/{id}/conversations/{conversationId}` | — | null | 移出对话 |

---

## 6. 复习 `/api/review`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/review/queue` | `sort=mastery|interval|subject`（默认 mastery）、`courseId`（省略=全部，0=未归课程，>0=指定课程） | 队列项数组：`{id,name,subject,courseId,courseName,documentId,documentTitle,chunkId,mastery,reviewCount,dueAt,dueLabel,dueNow,questionReady,questionType}` | 复习队列（含来源与题型） |
| GET | `/api/review/items/{itemId}/question` | — | `{id,itemId,type,stem,options:[{key,text}]}`（不返回答案；填空/主观题 options=[]） | 取当前题；无 GENERATED 会按资料现场生成（失败回退旧题） |
| POST | `/api/review/items/{itemId}/question/regenerate` | — | 同题目结构（新 id，保持题型） | 换一题（避开已有题干） |
| POST | `/api/review/items/{itemId}/answer` | `{chosenKey?,answerText?,questionId?}` | `{correct,type,subjective,score,feedback,correctKey,referenceAnswer,explanation,mastery,questionId,itemId}` | 判分并更新掌握度/到期/会话统计；主观题由 AI 评分（0–100，≥60 答对） |
| POST | `/api/review/generate` | `{courseId,count?（默认5，上限8）,types?:["SINGLE","MULTI","JUDGE","FILL","SHORT","ESSAY","ALGO"]}` | `{courseId,courseName,generated,failed,types,sourceDocCount,itemIds}` | 按课程资料多资料公平出题并写入题库 |
| DELETE | `/api/review/items/{itemId}` | — | null | 移除复习项（级联题目/选项/作答） |
| POST | `/api/review/start` | `{itemIds?:number[]}` | `{sessionId,itemIds}` | 开始一轮复习（不传取最低掌握度最多 20 项） |

---

## 7. 出卷 `/api/exam-papers`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/exam-papers` | — | 摘要数组：`{id,title,courseId,courseName,referenceTitle,questionCount,totalScore,durationMinutes,createdAt}` | 我的试卷 |
| POST | `/api/exam-papers/reference/parse` | multipart `file`（pdf/docx/doc/pptx/ppt/txt/md，≤15MB） | `{filename,title,text,charCount}` | 解析参考试卷为文本（不落库） |
| POST | `/api/exam-papers/generate` | `{courseId,title?,counts:{SINGLE,MULTI,JUDGE,FILL,SHORT,ESSAY,ALGO}(每类0–15，合计1–40),referenceText?,referenceTitle?}` | 试卷详情（同 GET /{id}） | 按课程资料分题型生成整卷并保存 |
| GET | `/api/exam-papers/{id}` | — | `{id,title,courseId,courseName,referenceTitle,blueprint,paperJson,content,answerContent,createdAt}` | 试卷详情；`content` 为试卷 Markdown（无答案），`answerContent` 为答案解析 Markdown |
| DELETE | `/api/exam-papers/{id}` | — | null | 删除试卷（只删试卷） |
| GET | `/api/exam-papers/{id}/download` | `part=paper|answer`（默认 paper） | Markdown 文件附件 | 下载试卷 / 答案解析 |

---

## 8. 模型配置 `/api/llm-configs`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/llm-configs` | — | `LlmConfigVO[]`：`{id,name,scope,baseUrl,apiKeyMasked,model,models:[{model,vision,isDefault}],dim,isDefault,providerCode,extraParams}` | 我的链接配置（含各模型） |
| GET | `/api/llm-configs/presets` | — | `ProviderPresetVO[]`：`{key,name,baseUrl,protocol,chatModels,embedModels}` | 厂商预设 |
| POST | `/api/llm-configs` | `{name,scope?(CHAT/EMBED/ASR/OCR，默认 CHAT),baseUrl,apiKey,model?,modelItems?:[{model,vision?}],defaultModel?,dim?,isDefault?,extraParams?}` | LlmConfigVO | 新建链接；同用户同 scope 同 URL+Key 自动合并模型；旧 `model` 单模型字段兼容 |
| PUT | `/api/llm-configs/{id}` | 同上；`apiKey` 留空表示不修改 | LlmConfigVO | 编辑链接/模型列表/默认/视觉 |
| DELETE | `/api/llm-configs/{id}` | — | null | 删除链接及模型绑定 |
| POST | `/api/llm-configs/{id}/api-key` | — | `{apiKey}` | 读取明文 Key 供编辑回填（仅本人） |
| POST | `/api/llm-configs/{id}/test` | — | ConnectionTestVO `{ok,latencyMs,models,tokenIn,tokenOut,costEstimate,capabilities}` | 测试已保存配置 |
| POST | `/api/llm-configs/models` | `{baseUrl,apiKey?,providerCode?}` | `RemoteModelVO[]`：`{id,ownedBy,contextLength}` | 拉取厂商远程模型列表 |
| POST | `/api/llm-configs/test-draft` | `{baseUrl,apiKey,model,providerCode}` | ConnectionTestVO | 未保存表单测试连接 |

---

## 9. 对话预设 / 创意工坊 `/api/presets`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/presets` | — | PresetVO[] | 我的预设 + 系统预设 |
| GET | `/api/presets/{id}` | — | PresetVO | 预设详情 |
| POST | `/api/presets` | PresetSaveDTO：`{name,description?,helpLevel?(AUTO/L1/L2/L3),prompt?,params?:{temperature?,max_tokens?,rules.*?}}` | PresetVO | 新建预设 |
| PUT | `/api/presets/{id}` | PresetSaveDTO | PresetVO | 修改预设 |
| DELETE | `/api/presets/{id}` | — | null | 删除预设（系统/非本人受限） |
| POST | `/api/presets/{id}/clone` | — | PresetVO | 克隆为我的预设 |
| GET | `/api/presets/market` | — | PresetVO[] | 工坊市场（已发布） |
| GET | `/api/presets/{id}/export` | — | PresetPackage | 导出预设包 |
| POST | `/api/presets/import` | PresetPackage | PresetVO | 导入预设包（`learnassist.preset/v2`，兼容 v1） |
| POST | `/api/presets/{id}/publish?published=true` | query `published`（默认 true） | PresetVO | 发布/下架到工坊 |

**PresetVO**：`id,code,name,description,helpLevel,isSystem,editable,prompt,params,author,version,published,installCount,tags,mine`。
**PresetPackage**：`format('learnassist.preset/v2'),code,name,description,author,version,helpLevel,prompt,modelParams,params,rules,tags,sourceId`。

---

## 10. 系统配置 `/api/config`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/config/asr-endpoint` | — | `{endpoint}` | 读取旧版 ASR 外部端点 |
| PUT | `/api/config/asr-endpoint` | `{endpoint}`（http(s) URL 或空串） | `{endpoint}` | 保存旧版 ASR 端点（兼容兜底） |
| GET | `/api/config/asr-mode` | — | `{mode: "local"|"cloud"}` | 语音识别处理方式 |
| PUT | `/api/config/asr-mode` | `{mode}` | `{mode}` | 保存（local 浏览器模型 / cloud 端点） |
| GET | `/api/config/ocr-mode` | — | `{mode}` | 图片 OCR 处理方式 |
| PUT | `/api/config/ocr-mode` | `{mode}` | `{mode}` | local / cloud |
| GET | `/api/config/embedding-mode` | — | `{mode:"local"|"semantic"|"cloud"}` | 向量检索方式 |
| PUT | `/api/config/embedding-mode` | `{mode}` | `{mode}` | local 哈希 / semantic 浏览器 MiniLM / cloud EMBED |
| GET | `/api/config/cloud-selection` | — | `{asrConfigId,ocrConfigId,embedConfigId}` | 各类云端模式当前选用的链接 id（null=默认） |
| PUT | `/api/config/cloud-selection` | `{scope:"ASR"|"OCR"|"EMBED",configId?:number|null}` | 同 GET | 选择/清空云端端点 |
| GET | `/api/config/local-models/delivery` | — | `{delivery:"server"|"client"}` | 本地模型投递方式 |
| POST | `/api/config/local-models/whisper/download` | — | 下载结果 Map | 服务端下载 Whisper（仅 server 模式，否则 20003） |
| POST | `/api/config/local-models/minilm/download` | — | 下载结果 Map | 服务端下载 MiniLM（仅 server 模式） |

---

## 11. 语义索引 `/api/semantic`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/semantic/status` | — | `{modelKey:"local-minilm-l6-v2",total,missing}` | 浏览器语义向量覆盖情况 |
| GET | `/api/semantic/chunks?limit=8` | `limit`（1–50） | `[{id,content}]` | 取尚未建语义向量的知识块（供浏览器 MiniLM 计算） |
| POST | `/api/semantic/embeddings` | `{rows:[{chunkId,vector:number[384]}]}` | 写入结果 Map | 回存浏览器计算的向量（校验归属，补零到 1536） |

---

## 12. 学习统计 `/api/stats`

| 方法 | 路径 | 请求 | 返回/输出 | 说明 |
|---|---|---|---|---|
| GET | `/api/stats/overview?range=30d` | `range` | `{newDocsThisWeek,totalChats,independentRate}` | 概览（非 L1 助手占比） |
| GET | `/api/stats/detail?range=30d` | `range` | `{range,overview,trend:[{date,helpCount,independentRate}],mastery:[...],cost:[...],totalCost,totalTokens}` | 详细统计 |
| GET | `/api/stats/understanding?range=30d` | `range` | `{range,points:[{date,total,helpful,resolved,resolvedRate,helpfulRate}],total,helpful,resolved,resolvedRate}` | 理解度曲线（help_event） |
| GET | `/api/stats/export?range=30d` | `range` | `text/csv` 文件（`learnassist-stats.csv`，UTF-8 BOM） | 统计 CSV 导出 |

---

## 13. 待办、任务、搜索与概念 `/api/todos|tasks|search|concepts`

| 方法 | 路径 | 请求 | 返回 data | 说明 |
|---|---|---|---|---|
| GET | `/api/todos` | — | 待办数组 | 我的待办（未完成优先等） |
| POST | `/api/todos` | `{title?,source?}` | `{id,title,done:false}` | 新建待办 |
| PATCH | `/api/todos/{id}/toggle` | — | null | 切换完成状态（仅本人） |
| GET | `/api/tasks/running` | — | 任务数组 | PENDING/RUNNING 任务 |
| GET | `/api/tasks` | — | 任务数组 | 全部状态任务（含 DONE/FAILED/CANCELLED） |
| POST | `/api/tasks/{id}/cancel` | — | null | 取消解析任务（仅本人） |
| GET | `/api/search?q=` | `q` | `[{type:"DOC"|"CHAT",id,title,kind}]` | 全局搜索（资料标题 + 历史提问，各最多 6 条） |
| GET | `/api/concepts?limit=40` | `limit`（1–200） | `[{concept,docCount}]` | 概念列表（概念脉络） |
| GET | `/api/concepts/{concept}/documents` | — | 文档数组（含 docId/docTitle 等） | 某概念出现在哪些资料 |
| GET | `/api/documents/courses` | — | 课程列表 `[{id,name,docCount,...}]` | 兼容旧前端的课程列表（现前端主要用 /api/courses） |

---

## 14. 帮助反馈、AI 产物、数据导出、健康与代理

| 方法 | 路径 | 请求 | 返回/输出 | 说明 |
|---|---|---|---|---|
| POST | `/api/help-events/feedback` | `{messageId,helpful,note?}` | null | 回答有用/无用反馈（更新对应 help_event.helpful） |
| GET | `/api/artifacts/{id}` | — | ArtifactVO：`{id,title,kind,format,messageId,createdAt,content}` | AI 产物详情（含正文） |
| GET | `/api/artifacts/{id}/download` | — | Markdown/TXT 附件 | 下载 AI 产物 |
| GET | `/api/data/export/summary` | — | `{documents,conversations,messages,reviewItems,presets}` | 导出前数据条数 |
| POST | `/api/data/export` | — | `{format:"learnassist.data/v1",exportedAt,summary,documents,conversations,messages,reviewItems,presets}` | 导出当前用户学习数据包 |
| GET | `/api/health` | 公开 | `{status:"UP",service:"learnassist-backend",version:"0.1.0"}` | 健康检查 |
| GET | `/api/local-models/proxy/**` | 路径：`/api/local-models/proxy/{owner}/{repo}/{file...}` | 二进制流 | 透传 hf-mirror 下载白名单模型文件到浏览器（不落盘）；无 API Key 校验公开路径之外，受当前会话鉴权保护 |

> 说明：前端帮助页的问题反馈调用 `POST /api/feedback`，后端截至本版未注册该路径（`/api/help-events/feedback` 是回答级帮助反馈）；详见 06「已知缺口」。


## 15. 掌上服务 `/api/lan`（2026-12-30 新增）

> 仅在桌面单机版（`prod,single`）使用；服务状态与已配对设备保存在内存，桌面退出/后端重启后失效。管理接口仅本机回环可调用；非回环请求必须使用已配对设备令牌（`la-token`）。

| 方法 | 路径 | 访问限制 | 请求 | 返回/说明 |
|---|---|---|---|---|
| GET | `/api/lan/status` | 仅本机回环 | — | `{enabled, code, codeExpiresAt, addresses[], devices:[{id,name,ip,pairedAt,lastSeenAt}]}`；配对码过期自动清空 |
| POST | `/api/lan/start` | 仅本机回环 | 可选 `{addresses:["http://...", ...]}` | 开启服务并生成 6 位配对码（5 分钟）；由关闭转开启时清空旧设备；已开启时仅刷新码与地址 |
| POST | `/api/lan/refresh` | 仅本机回环 | — | 生成新配对码，保留已配对设备 |
| POST | `/api/lan/stop` | 仅本机回环 | — | 关闭服务、清空配对码并注销全部设备令牌 |
| POST | `/api/lan/devices/{id}/revoke` | 仅本机回环 | — | 断开指定设备并注销其令牌 |
| POST | `/api/lan/pair` | 非回环可达（需服务开启 + 有效配对码） | `{code, deviceName?}` | 成功返回 `AuthResultVO`（accessToken/refreshToken/expiresIn=604800/user）；配对码单次使用，连续输错 10 次锁定至刷新 |

配对与访问规则：

- 掌上服务关闭时：非回环除 `/api/health` 外全部 403（`{code:20003,message:"电脑端未开启掌上服务"}`）；开启后除 `/api/health`、`/api/lan/pair` 外必须携带已配对设备令牌。
- 设备令牌由配对时调用本地用户登录会话生成（有效期由 7200s 延长为 7 天）；`/api/lan/**` 管理接口与 `/api/auth/local-login` 即使携带设备令牌也会因非回环被拒绝（`20003`：`该操作仅限本机使用` / `本地免登录仅限本机使用`）。
- 转发头加固：`LanAccessUtil.resolveClientIp` 对回环直连但带 `CF-Connecting-IP` / `X-Forwarded-For` / `X-Real-IP` / `Forwarded` 的请求按非回环处理（防止隧道/中继绕过）。
- 桌面端与中继集成及验证见 `07-桌面端安卓端与内置公网中继.md` 与 `desktop/README.md`、`relay/README.md`。
