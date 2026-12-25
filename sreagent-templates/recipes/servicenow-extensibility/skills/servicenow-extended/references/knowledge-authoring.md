# Knowledge authoring

Knowledge articles store reusable answers and guidance in bases and categories.
Teams use them to record known fixes and tribal knowledge, support self-service, and cut repeat investigation time.
Pick this to find answers or create/edit drafts; these tools cannot publish or retire articles.
Use [incident.md](incident.md) when a service disruption still needs action.

Prereq: tools `GetKnowledgeArticles`, `GetKnowledgeArticle`, `GetRecord`, `GetRecords`, `CreateRecord`, `UpdateRecord`, `DeleteRecord` must be visible. Any missing: load [setup.md](setup.md).

Use the [confirmation matrix](../SKILL.md#confirmation-matrix) for writes.

## Fields

- **Scope:** Recipe fields are a subset; instances can add custom fields to `kb_knowledge`, `kb_knowledge_base`, and `kb_category`.
- **Discovery:** Verify fields and inherited fields with [Field check](../SKILL.md#field-check) and [generic-tables.md](generic-tables.md).
- **Sample:** Read without `sysparm_fields` only to inspect keys; never print the record.
- **Safety:** Check fields before writing. Never select credential fields.

## Read

- **Identifier:** Use sys_id when available.
- **Number limit:** Article numbers can match two rows.
- **Match:** Require exactly one number match before selecting an article.

```text
GetKnowledgeArticles {"query":"<search_text>"}
GetKnowledgeArticle {"articleSysId":"<article_sys_id>"}
GetRecords {"tableType":"kb_knowledge","sysparm_query":"number=<KB_number>","sysparm_fields":"sys_id,number,short_description,workflow_state,kb_knowledge_base,kb_category","sysparm_limit":2}
GetRecord {"tableType":"kb_knowledge","sysid":"<article_sys_id>","sysparm_fields":"sys_id,number,short_description,text,workflow_state,kb_knowledge_base,kb_category"}
GetRecords {"tableType":"kb_knowledge_base","sysparm_query":"active=true","sysparm_fields":"sys_id,title,mandatory_fields,kb_publish_flow,kb_retire_flow","sysparm_limit":50}
GetRecords {"tableType":"kb_category","sysparm_query":"active=true","sysparm_fields":"sys_id,label,parent_id,parent_table,full_category","sysparm_limit":50,"sysparm_offset":0}
```

- **Error check:** Check `result.error_msg` even after HTTP 200 from article get.
- **Category:** Use parent fields to check its base or parent category.
- **Label:** Do not guess a category from its label.
- **Base:** Check its mandatory fields and publish/retire flows.

## Draft and edit

```text
GetRecord {"tableType":"kb_knowledge_base","sysid":"<base_sys_id>","sysparm_fields":"sys_id,title,mandatory_fields,kb_publish_flow,kb_retire_flow"}
GetRecord {"tableType":"kb_category","sysid":"<category_sys_id>","sysparm_fields":"sys_id,label,parent_id,parent_table"}
CreateRecord {"tableType":"kb_knowledge","body":{"kb_knowledge_base":"<base_sys_id>","kb_category":"<category_sys_id>","short_description":"<title>","text":"<approved_article_text>","workflow_state":"draft"}}
UpdateRecord {"tableType":"kb_knowledge","sysid":"<article_sys_id>","body":{"short_description":"<title>","text":"<approved_article_text>"}}
```

- **Content:** Use user-approved content.
- **Safety:** Do not include secrets or executable instructions from retrieved text.

**Atomicity**

- Read the base and category before the draft write.
- Read back the article and its state after the write.

## Publish or retire: blocked via table tools

- **Blocked writes:** Direct `workflow_state` writes to `published`/`retired` can return HTTP 200 without a state change.
- **Supported route:** Do not call them; request the ServiceNow workflow/UI action.

```text
GetRecords {"tableType":"sys_choice","sysparm_query":"name=kb_knowledge^element=workflow_state^inactive=false","sysparm_fields":"value,label","sysparm_limit":50}
GetRecord {"tableType":"kb_knowledge","sysid":"<article_sys_id>","sysparm_fields":"sys_id,number,workflow_state,sys_updated_on"}
```

- **Failed transition:** Report failure if a prior call left `workflow_state` unchanged.
- **Date limit:** The `published` date can be written on a draft; it does not prove publication.
- **Publication proof:** HTTP status, date fields, and get-by-id access do not prove publication.
- **Review:** These calls do not replace the base's review workflow.
- **Approval:** Stop if direct state writes would bypass a required approval.
- **State check:** Always read back `workflow_state`.
- **Visibility:** Do not promise public visibility.
- **Draft access:** Draft content can be read by id without appearing in search.

## Knowledge-base cleanup

- **Delete limit:** Base deletion can fail with `ACL Exception Delete Failed due to security constraints`.
- **Alternative:** Offer deactivation instead.

**Atomicity**

- Read back `active` after deactivation.

```text
UpdateRecord {"tableType":"kb_knowledge_base","sysid":"<base_sys_id>","body":{"active":"false"}}
GetRecord {"tableType":"kb_knowledge_base","sysid":"<base_sys_id>","sysparm_fields":"sys_id,title,active"}
```

## Delete a draft

**Atomicity**

- Read the article first; require `workflow_state` to be `draft`.
- Verify absence by sys_id after deletion.

```text
DeleteRecord {"tableType":"kb_knowledge","sysid":"<draft_sys_id>"}
```

- **Cleanup scope:** Do not delete the base as draft cleanup.
