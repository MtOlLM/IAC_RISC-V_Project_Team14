# RISC-V 32IMAF
**Team 14, ELEC50010 Instruction Architectures and Compilers**
**Project:** pipelined RV32IMAF processor with branch prediction, a two-level cache hierarchy, Zicsr and Zba

#### Team members: Martin, Rupert, Sonia, Xichao

---

This is our joint statement for this group project

### Individual Statements

| Name   | CID      | Statement                                  |
|--------|----------|--------------------------------------------|
| Martin | 02654816 | [Martin's Statement](statements/Martin.md) |
| Rupert | 02675126 | [Rupert's Statement](statements/Rupert.md) |
| Sonia  |          | [Sonia's Statement](statements/Sonia.md)   |
| Xichao |          | [Xichao's Statement](statements/Xichao.md) |


## Atomic extension

The atomic branch implements the nine instructions in the reference card.
See [the implementation and tests](tb/ATOMIC.md).

Run the atomic tests from the repository root:

```bash
bash tb/run_atomic.sh
```