# CSV 主键对账与发布检查

用业务主键对齐两份 CSV 快照，找出新增、删除和修改的记录。库存迁移、商品发布和定期数据导出可以复用 MoonBit 库，也可以在 CI 中用命令行按规则放行。

## 快速运行

安装 [MoonBit 工具链](https://www.moonbitlang.com/download) 和 Node.js 24。首次使用可复制以下命令。已有仓库时，从项目根目录的 `moon update` 开始。

```sh
git clone https://github.com/WanderHY/csv-reconcile.git
cd csv-reconcile
moon update
moon run cmd/main -- examples/inventory/baseline.csv examples/inventory/candidate.csv --key warehouse --key sku --summary
```

预期看到 `1 added, 1 removed, 1 changed, 1 unchanged` 和 `Gate: PASS`。默认允许有差异。将 `--summary` 换成 `--diff`，即可在终端按主键查看改动。例如，库存样例会在 `["North","A001"]` 下显示 `"quantity": "10" -> "11"`。该视图参考了 [csv-diff 的人读差异报告](https://github.com/simonw/csv-diff)。

**哪些字段影响的记录最多？** 在仓库源码中运行：

```sh
moon run cmd/main -- examples/export/baseline.csv examples/export/candidate.csv --key sku --columns
```

样例中 `exported_at` 有 3 条记录变化，`price` 和 `stock` 各有 1 条。统计只计入主键匹配且两表共有的字段；新增和删除的记录另列在总数中。列按影响记录数降序排列，同数按列名排序。此模式可以与 `--policy` 配合使用，输出保留规则判定，省略业务主键和单元格值。库调用使用 `report.column_changes()`。

**只想确认两次导出的业务内容一致？** 加上 `--check`。下面两份文件只重排了行和列，结果为 `PASS`。新增、删除、修改记录或增删列都会使检查退出 `1`。

```sh
moon run cmd/main -- examples/ci/baseline.csv examples/ci/reordered.csv --key job --key region --check --summary
```

**每天按同一套规则核对商品导出。** 把主键、限额和保护列保存到 [policy.json](examples/export/policy.json)。本地和 CI 可以共用这份文件，每次只需换两份 CSV 的路径。

```sh
moon run cmd/main -- examples/export/baseline.csv examples/export/candidate.csv --policy examples/export/policy.json --summary
```

```text
Rows: 0 added, 0 removed, 3 changed, 0 unchanged
Columns: 0 added, 0 removed
Changed rows counted toward limit: 1 of 1 allowed
Gate: REJECT
  protected-column-changed "price": observed 1, limit 0
```

退出码为 `1`。示例规则豁免导出时间戳，A001 的价格和库存同时改动，按主键计为一条，符合数量上限。价格保护单独拒绝了此次发布。去掉 `--summary` 即可在 JSON 中核查所有字段的前后值，包括时间戳。[全部示例与预期结果](examples/README.md)

### 如何填写规则文件

规则文件是一个 UTF-8 JSON 对象。只做对账时写 `{"keys":["sku"]}` 即可。需要复合键时，按业务顺序列出多个列名。

| 字段 | 写法 | 作用 |
| --- | --- | --- |
| `keys` | 非空字符串数组，必填 | 依次用这些列匹配记录 |
| `max_added`、`max_removed`、`max_changed` | 0 至 2147483647 的十进制整数 | 分别限制新增、删除、修改的记录数 |
| `except_from_limit` | 列名数组 | 指定哪些列的变化可豁免 `max_changed` 计数 |
| `protect` | 列名数组 | 指定禁止删除或修改值的业务列 |
| `same_columns`、`check` | `true` 或 `false` | 分别启用列集合一致检查、完整快照一致性检查 |

使用规则文件时，所有业务规则都写在文件里，展示方式在命令行选择。工具会指出未知字段、重复的 JSON 字段和类型错误，并以退出码 `2` 结束。

## 输入、结果和退出码

对账时若两份解码文本完全相同，工具只解析一份快照并验证主键，然后返回未变记录数。即使文件内容相同，重复键、缺失主键和格式错误仍会报错。

列名以 `--` 开头时使用等号形式，例如 `--key=--check` 或 `--protect=--amount=net`。规则文件中直接写原始列名即可。命令行漏填列名时会报错并退出 2。

- 文件使用 UTF-8，第一条 CSV 记录必须为表头。支持可选 BOM、LF 或 CRLF、用双引号包住的逗号或换行，以及用 `""` 表示一个引号。引号内的换行统一为 LF。每条记录的字段数必须和表头相同。
- `--key COLUMN` 可重复，顺序决定复合键各分量。比较保留大小写、前导零和非空白值周围的空格。缺少主键列、空白键值或重复键属于输入错误。重复键诊断给出候选或基准一侧、当前记录的起始物理行号及重复前的原行号。
- 同一键仅比较两侧共有的非键列。新增与删除的列单独列出。新增与删除的记录包含对应快照的全部值。修改键值会形成一条删除和一条新增。记录和列按 UTF-16 字典序输出，纯重排行列时报告不变。
- `--max-added N` 和 `--max-removed N` 限制新增和删除的数量，达到上限仍可通过。`--same-columns` 保持列名集合一致。`--protect COLUMN` 可重复，用于保护基准中的非键列。候选删除该列或修改匹配记录的相应值，均触发规则。新增和删除的记录由数量规则处理。
- `--check` 等同于 `--same-columns --max-added 0 --max-removed 0 --max-changed 0`。需要允许部分变更时，可直接指定各项限额。和 `--check` 混用正限额或豁免列会得到配置错误。单独使用 `-h` 或 `--help` 可查看参数和可复制的示例。
- `--max-changed N` 限制发生字段修改的匹配记录数。同一键的多个字段发生修改只计一条。配合可重复的 `--except-from-limit COLUMN` 可豁免两侧共有的非键列。豁免只影响这一项限额，字段详情与保护规则仍使用完整差异。拼错、重复或只存在于一侧的豁免列会报配置错误。
- 退出 `0` 表示通过当前规则，退出 `1` 表示规则拒绝。默认在标准输出生成完整 JSON。使用 `--summary` 可查看计数与规则结果；使用 `--diff` 还可查看增删的列名和主键，以及修改字段的前后值。字段内的换行和引号按 JSON 字符串转义。退出 `2` 时，各种展示方式都在标准错误输出诊断 JSON。

程序将两份快照读入内存。对已经按主键严格升序或降序排列的导出，索引构建只需线性处理；降序索引会原地反转，用户无需先重排文件。复合键按指定的列顺序比较。输出包含原始字段值，应按源数据的权限管理报告。

## MoonBit 库用法

可用 `moon add WanderHY/csv-reconcile` 安装 Mooncakes 上的最新发行版。在你的包的 `moon.pkg` 中导入。

```moonbit
import {
  "WanderHY/csv-reconcile" @reconcile,
}
```

```moonbit
///|
test "protect quantity during a migration" {
  let baseline = "warehouse,sku,quantity\nNorth,A001,10\n"
  let candidate = "warehouse,sku,quantity\nNorth,A001,11\n"
  guard! @reconcile.reconcile(baseline, candidate, ["warehouse", "sku"]) is Ok(report)
  let gate = @reconcile.Gate::new(protected_columns=["quantity"])
  guard! gate.evaluate(report) is Ok(decision)
  assert_false(decision.passed)
}
```

`reconcile` 接收已解码的两个字符串和键列数组，返回 `Result[Report, Issue]`。`Gate::evaluate` 返回 `Result[Decision, Issue]`，其中 `Decision` 可区分通过与规则拒绝。自 0.2.0 起，可通过 `Gate::new(max_changed=1, except_from_limit=["exported_at"])` 设置业务修改量上限，或用 `report.count_changed_except(["exported_at"])` 读取该口径的行数。

## 开发与自检

Python 3.10 或更新版本用于独立测试，两份脚本仅使用标准库。

```sh
moon check --deny-warn
moon fmt --check
moon build --release --deny-warn
moon test --deny-warn
python scripts/check_cli.py
python scripts/check_package.py
```

`check_cli.py` 检查六个业务场景、无效输入及 24 组独立 CSV 对照案例，每组再重排行列验证确定性。`check_package.py` 将本地打包产物解压到临时目录，由独立 MoonBit 模块调用公开 API。运行 `python scripts/check_package.py --registry` 可从 Mooncakes 安装本版、调用库并复验包内的发布规则和迁移样例。

项目使用 [Apache-2.0](LICENSE)。CSV 解析复用 Wayfarer 0.1.0，文件读取复用 `moonbitlang/x` 0.5.6。对账、发布规则、示例和验证由本期实现。 [立项范围与来源](docs/design.md)
