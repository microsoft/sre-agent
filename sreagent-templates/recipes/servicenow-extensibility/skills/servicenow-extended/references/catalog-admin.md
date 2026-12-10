# Catalog administration

Catalog administration defines orderable items, categories, form variables, and reusable variable sets.
Catalog owners use these definitions to publish what employees can order and collect the information needed for fulfillment.
Pick this to browse or edit definitions; use [ritm.md](ritm.md) to order an item.

Prereq: tools `GetCatalogs`, `GetCatalogCategories`, `GetCatalogItems`, `GetCatalogItem`, `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to catalog, category, item, and variable tables.
- **Discovery:** Verify fields and inherited fields with [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md).
- **Sample:** Read without `sysparm_fields` only to inspect keys; never print the record.
- **Safety:** Check fields before writing. Never select credential fields.

## Browse

```text
GetCatalogs {"sysparm_limit":20}
GetCatalogCategories {"catalogId":"<catalog_sys_id>","sysparm_limit":50,"sysparm_offset":0}
GetCatalogItems {"sysparm_limit":20,"sysparm_catalog":"<catalog_sys_id>","sysparm_category":"<category_sys_id>","sysparm_text":"<search_text>"}
GetCatalogItem {"sys_id":"<item_sys_id>"}
GetRecord {"tableType":"sc_category","sysid":"<category_sys_id>","sysparm_fields":"sys_id,title,sc_catalog,parent,active"}
GetRecord {"tableType":"sc_cat_item","sysid":"<item_sys_id>","sysparm_fields":"sys_id,name,short_description,category,sc_catalogs,active"}
GetRecords {"tableType":"item_option_new","sysparm_query":"cat_item=<item_sys_id>^ORDERBYorder","sysparm_fields":"sys_id,name,question_text,type,mandatory,cat_item,variable_set","sysparm_limit":50}
```

- **Arguments:** Do not invent paging arguments for catalog item tools.
- **Paging:** Use `GetRecords` when more records are needed.
- **Fresh items:** Text search can lag after create; use a category filter or table read.

## Create

- **Catalog match:** The category's `sc_catalog` must match the selected catalog.
- **Mismatch:** An item/category catalog mismatch fails with `Validate Category`.
- **Parent limit:** Creating a category under a parent in a different catalog is accepted.
- **Types:** `1` Yes/No, `2` Multi Line Text, `6` Single Line Text, `25` Masked.

**Atomicity**

- Verify the catalog and category before creating an item.
- Check the parent's catalog before creating a child category; the insert does not check consistency.
- Read `GetCatalogItem` to verify variable definitions before ordering.

```text
CreateRecord {"tableType":"sc_category","body":{"title":"<category_title>","sc_catalog":"<catalog_sys_id>"}}
CreateRecord {"tableType":"sc_category","body":{"title":"<child_title>","sc_catalog":"<catalog_sys_id>","parent":"<parent_category_sys_id>"}}
CreateRecord {"tableType":"sc_cat_item","body":{"name":"<item_name>","short_description":"<summary>","sc_catalogs":"<catalog_sys_id>","category":"<category_sys_id>"}}
CreateRecord {"tableType":"item_option_new","body":{"cat_item":"<item_sys_id>","name":"<variable_name>","question_text":"<label>","type":"6","mandatory":"false"}}
```

- **Variable key:** Use `name` when ordering.
- **Label:** `question_text` is the label, not the variable key.
- **Fulfillment:** These templates do not configure fulfillment.
- **Default tasks:** New items ordered without a workflow can still receive default delivery-plan tasks.
- **Required text:** `mandatory:"true"` makes the text variable required.
- **Masked values:** These are not a safe secret store; see [ritm.md](ritm.md#lookup-and-read-variables).

## Update, move, or deactivate

**Atomicity**

- Read each target and check its parent links first.
- Before a move, verify the new category is in the same catalog.
- After a move, read back category and browse it.
- After deactivation, read back `active`.

```text
UpdateRecord {"tableType":"sc_category","sysid":"<category_sys_id>","body":{"title":"<new_title>"}}
UpdateRecord {"tableType":"sc_cat_item","sysid":"<item_sys_id>","body":{"short_description":"<new_summary>"}}
UpdateRecord {"tableType":"item_option_new","sysid":"<variable_sys_id>","body":{"question_text":"<new_label>"}}
UpdateRecord {"tableType":"sc_cat_item","sysid":"<item_sys_id>","body":{"category":"<new_category_sys_id>"}}
UpdateRecord {"tableType":"sc_cat_item","sysid":"<item_sys_id>","body":{"active":"false"}}
```

- **Compatibility:** Do not change existing variable keys unless the user approves the risk.
- **Deactivated item:** Ordering fails `Security constraints prevent ordering of Item`.
- **Ordering:** Use the RITM capability.
