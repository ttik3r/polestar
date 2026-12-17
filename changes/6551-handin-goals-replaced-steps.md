---
section: players
---

- Fixed a Lua error (`bad argument #1 to 'IsQuestFlaggedCompleted'` / nil `laterOf` cache index) when `QUEST_LOG_UPDATE` or step evaluation checked a latched untied collect goal after `Guides.Replace` shifted step indices (#6551).
