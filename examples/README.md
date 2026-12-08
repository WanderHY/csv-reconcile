# 可复现示例

先在项目根目录运行 `moon update`。以下场景使用自编数据。

## 1. 库存迁移对账

```sh
moon run cmd/main -- examples/inventory/baseline.csv examples/inventory/candidate.csv --key warehouse --key sku
```

退出 0。`North/C003` 新增，`North/B009` 删除，`North/A001` 数量从 `10` 变成 `11`，`South/A001` 保持不变。同一个 SKU 在不同仓库属于不同记录。

## 2. 商品发布保护价格

```sh
moon run cmd/main -- examples/catalog/baseline.csv examples/catalog/candidate.csv --key market --key sku --protect price
```

退出 1。报告含 `protected-column-changed`，指出 `price` 有 1 条变更。`CN/A001` 的价格从 `19.90` 变为 `20.00`，`US/A001` 的标题变更仍可在报告中检查。

## 3. CI 校验导出

```sh
moon run cmd/main -- examples/ci/baseline.csv examples/ci/reordered.csv --key job --key region --check --summary
moon run cmd/main -- examples/ci/baseline.csv examples/ci/duplicate.csv --key job --key region
```

第一条退出 0，新增、删除、变更均为 0，保持不变的记录有 2 条。第二条退出 2，标准错误中的 `duplicate-key` 指出复合键 `["daily","eu"]` 在候选文件第 5 行重复，首次出现在第 2 行。键值按调用者指定的列顺序排列，带引号的跨行记录按物理行号定位。

## 4. 定时导出的时间戳与业务修改

```sh
moon run cmd/main -- examples/export/baseline.csv examples/export/candidate.csv --key sku --summary --max-changed 1 --except-from-limit exported_at
moon run cmd/main -- examples/export/baseline.csv examples/export/candidate.csv --policy examples/export/policy.json --summary
```

三条记录的时间戳都变了，只有 A001 的库存和价格也发生了变更。两次摘要均显示 3 条修改，1 条计入上限。第一条命令达到上限，退出 0。第二条读取[商品导出规则](export/policy.json)，其中额外保护 `price`，因此拒绝 A001 的价格修改，退出 1。完整 JSON 可核对价格从 `19.90` 变为 `20.00`。

## 5. 迁移时丢失账号前导零

```sh
moon run cmd/main -- examples/migration/baseline.csv examples/migration/rekeyed.csv --key account --key currency --check --diff
```

退出 1。人民币账号从 `0007` 变成 `7`，报告原键删除、新键新增。美元账号保持不变。审核人员可以据此定位导入时把文本账号转成数字的错误。

## 6. 余额未变但接口列名被改

```sh
moon run cmd/main -- examples/migration/baseline.csv examples/migration/schema.csv --key account --key currency --same-columns --protect balance --diff
```

退出 1。两条匹配记录的公共字段均未改动，但 `balance` 被删除且新增了 `amount`，同时触发列集合检查和保护列删除检查。只看修改行数会漏掉这次接口变更。
