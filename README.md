# CSV 主键对账与发布检查

用业务主键对齐两份 CSV 快照，找出新增、删除和修改的记录。库存迁移、商品发布和定期数据导出可以复用 MoonBit 库，也可以在 CI 中用命令行按规则放行。

## 快速运行

安装 [MoonBit 工具链](https://www.moonbitlang.com/download) 和 Node.js 24。在项目根目录运行下面的命令。本项目使用 JavaScript 后端，已用 `moonc v1.0.0-rc1+3c0520448` 和 Node.js 24 验证。

```sh
moon update
moon run cmd/main -- examples/inventory/baseline.csv examples/inventory/candidate.csv --key warehouse --key sku
```

预期退出码为 `0`。`report` 显示 `North/C003` 新增、`North/B009` 删除，`North/A001` 的 `quantity` 从 `10` 变为 `11`。`South/A001` 保持不变。完整报告含 `schema_version`、`report`、`gate` 三个字段。

运行价格保护示例可看到退出码 `1`，并保留对账报告。

```sh
moon run cmd/main -- examples/catalog/baseline.csv examples/catalog/candidate.csv --key market --key sku --protect price
```

第三个场景包括重排通过、重复键报错两条路径。 [全部示例与预期结果](examples/README.md)

## 输入、结果和退出码

- 文件使用 UTF-8，第一条 CSV 记录必须为表头。支持可选 BOM、LF 或 CRLF、用双引号包住的逗号或换行，以及用 `""` 表示一个引号。引号内的换行统一为 LF。每条记录的字段数必须和表头相同。
- `--key COLUMN` 可重复，顺序决定复合键各分量。比较保留大小写、前导零和非空白值周围的空格。缺少主键列、空白键值或重复键属于输入错误。重复键诊断给出候选或基准一侧、当前记录的起始物理行号及重复前的原行号。
- 同一键仅比较两侧共有的非键列。新增与删除的列单独列出。新增与删除的记录包含对应快照的全部值。修改键值会形成一条删除和一条新增。记录和列按 UTF-16 字典序输出，纯重排行列时报告不变。
- `--max-added N` 和 `--max-removed N` 限制新增和删除的数量，达到上限仍可通过。`--same-columns` 保持列名集合一致。`--protect COLUMN` 可重复，用于保护基准中的非键列。候选删除该列或修改匹配记录的相应值，均触发规则。新增和删除的记录由数量规则处理。
- 退出 `0` 表示通过当前规则。退出 `1` 表示报告生成成功但规则拒绝，两种情况都使用标准输出。退出 `2` 表示参数、输入或规则配置错误，标准错误产生带 `schema_version` 和 `error` 的 JSON。

程序将两份快照读入内存。输出包含原始字段值，应按源数据的权限管理报告。

## MoonBit 库用法

发布后可用 `moon add WanderHY/csv-reconcile@0.1.0` 安装。在你的包的 `moon.pkg` 中导入。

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

`reconcile` 接收已解码的两个字符串和键列数组，返回 `Result[Report, Issue]`。`Gate::evaluate` 返回 `Result[Decision, Issue]`，其中 `Decision` 可区分通过与规则拒绝。两者可以独立调用。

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

`check_cli.py` 检查三个业务样例、无效输入及 24 组独立 CSV 对照案例，每组再重排行列验证确定性。`check_package.py` 将本地打包产物解压到临时目录，由独立 MoonBit 模块调用公开 API。公开发布后可加 `--registry` 从 Mooncakes 安装同一版本进行复验。

项目使用 [Apache-2.0](LICENSE)。CSV 解析复用 Wayfarer 0.1.0，文件读取复用 `moonbitlang/x` 0.5.6。对账、发布规则、示例和验证由本期实现。 [立项范围与来源](docs/design.md)
