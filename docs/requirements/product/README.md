# Product requirements

This directory tracks user scenarios, features and pages with outstanding work. Architectural mechanisms belong in [technical requirements](../technical/README.md). Requirements spanning both areas are in the [requirements index](../README.md#技术与产品交叉需求).

| Requirement | Scope |
| --- | --- |
| Voice album window | Open the Home library, select a photo and control a saved video through conversation. [Window and query scope](Voice-Album-Window.md) |
| User album | A page in the User section for captured images, videos and sources. The wider scope includes Skill and LLM photography, home window orientation, image analysis and natural-language search. [Album](User-Album-Memory-Plan.md#1-用户相册) · [Extended scope](User-Album-Memory-Plan.md#3-扩展范围摄影组件影像理解与自然语言检索) |
| User memory | An independent page in the same section for periodic incremental summaries, keywords, embeddings and source conversation indices. [Memory](User-Album-Memory-Plan.md#2-用户记忆) |

Both pages sit alongside Agent records. Their technical constraints stay with their requirements. Existing JPEG and history support covers only part of this scope. Partially delivered requirements remain here until all original acceptance conditions are met. [Maintenance rules](../README.md)

## Interaction requirements

- A chat home with both sides of the conversation, keyboard input and an in-session switch between Chat and Face. [Assistant chat and face](Assistant-Chat-and-Face.md)
- Built-in notes, alarm and clock windows. Navigation and AI-initiated interaction follow the shared contract. [Built-in utilities](Built-in-Utilities.md) · [Navigation boundaries](../Manual-Navigation-and-Agent-Interaction.md)
- Three recorded pronunciations and an editable Assistant name. Speech settings and acoustic interruption are implemented. Near-name discrimination and on-device acceptance remain open. [Personal wake name](Assistant-Name-Wake.md)
- External speech energy controls volume reduction, pause and resume after onset. [Two-level speech suppression](Assistant-Speech-Energy-Suppression.md)
- Assistant-managed alarms and countdowns with iOS notifications. [Alarms and timers](Alarms-and-Timers.md)
- Multiple cloud models, HTML presentation and continuous speech perception are tracked independently. WebKit browsing, screenshots and independent model drawing have a delivery archive. Model configuration and continuous speech retain their original acceptance scope. [Model, web and speech plan](Model-Web-Speech-Plan.md) · [WebKit archive](../../completed/WebKit-Actions-Plan.md)
