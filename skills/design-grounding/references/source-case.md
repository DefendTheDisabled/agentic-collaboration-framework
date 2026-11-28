# Design Grounding: Source Case & Evidence

## Source Case: SAMS Memory System (2026)

This skill was derived from empirical analysis of 236 messages across 2 R&D sessions in the SAMS development project.

### The Failure

SAMS was designed as an MCP server because 8/12 reference systems used MCP. Those reference systems were standalone memory servers communicating across process boundaries with arbitrary clients. SAMS was an integrated state system needing plugin-level access to its host for session monitoring, proactive injection, and activation-based retrieval.

The wrong architectural class was inherited from the landscape evaluation without derivation from integration requirements. It then propagated through 5 multi-agent review cycles (30+ detail-level issues found, zero questioning the deployment model) before the user identified it in one question: "Why MCP server instead of plugin?"

The flaw required a fundamental architecture revision.

### Key Statistics

- 12 memory systems evaluated in Phase 1 (99 messages)
- SPEC v0.6 produced through 6 versioned iterations in Phase 2b (137 messages)
- 5 review cycles (3 design critiques + 3 SPEC reviews + 2 Deep Research reports) — none questioned MCP
- 10 failure modes identified (FM-1 through FM-10)
- 5 user course corrections, each better at structural issues than agent reviews

### Evidence Documents

- an agent's methodology analysis of the case: the patterns that worked, the failure modes with their evidence, and the case narrative
- the user's written analysis of the failure
- a Partner's reassessment of the architecture, made in answer to the user's questions

### Cross-Domain Applicability

The principles generalize beyond software. Architecture identity defaulting, reference class error, cascade failure, and review depth asymmetry have structural analogs in:
- **Hardware design**: FPGA vs ASIC misselection based on reference designs rather than power/performance/integration requirements
- **Organizational design**: Mission drift where activities gradually diverge from founding purpose
- **Scientific methodology**: Peer review catching statistical errors but not research design flaws
