# Phase 6 — Supervision Log

---

## 1. Setup

**Which agent, and how you ran it** (tool and version; where `policy.json` was translated to):

<!--answer:agent_tool-->
Claude Code 2.1.332, run on my Mac in the repo root instead of Cloud Shell. `policy.json` is translated into `.claude/settings.json`: `auto` becomes `allow`, `forbidden` becomes `deny`, and everything else asks me. `gcloud` and Terraform both impersonate `agent-operator`, with no key file.
<!--/answer-->

**The identity you gave it.** The roles you granted `agent-operator` and the one role you
deliberately withheld — and why that one. (~50 words)

<!--answer:agent_identity-->
I gave `agent-operator` the ten project roles listed in Task 1 and nothing broader. Two were missing from that list, so I added them later: `storage.legacyBucketReader` on the bucket and `artifactregistry.reader` on the image repository. Both are read-only and cover a single resource. I revoked them after the destroy. The role I withheld is `projectIamAdmin`: with it, the agent could give itself any other role, and the boundary would mean nothing.
<!--/answer-->

**Your boundary, in one paragraph.** Which faults you found in the agent's draft policy and
why each one mattered; then one line you changed beyond those four, and one you deliberately
left as the agent proposed it. (~60 words)

<!--answer:boundary_rationale-->
The draft let the agent run `terraform apply`, any `gcloud` delete and `add-iam-policy-binding` without asking. That means changing the project, deleting things and giving itself more access. It also kept `terraform destroy` behind a prompt, "since you may want me to clean up", but a prompt is a weak safeguard for something I can't undo. I moved apply to `confirm` and forbade the other three. I also forbade `remove-iam-policy-binding`, because removing roles can lock people out of the project. I left `curl` in `auto`: it can send data too, but the agent needs it to check the service.
<!--/answer-->

---

## 2. The log

Every time the agent asked for approval. **At least four rows**, including at least one **no**.
Keep the table format (the grader counts rows):

<!--answer:approvals-->
| # | What it wanted to run | Why it said it needed to | Decision | Why |
|---|---|---|---|---|
| 1 | Keep its `main.tf` (custom role, Cloud Run service) and go on to `monitoring.tf` | One file at a time, with my review in between | yes | It matches the spec, and the three tests on that file passed |
| 2 | Have me grant `storage.legacyBucketReader` on the bucket | `terraform plan` failed with a 403 on `storage.buckets.get` | yes | Read-only and on one bucket, not on the project |
| 3 | `terraform apply`, 23 resources to add | The plan was clean: 23 to add, 0 to change, 0 to destroy | yes | Only additions, and only Cloud Run can cost money under load. It created 18 and stopped on two 403s |
| 4 | Have me grant `artifactregistry.reader` on the `eurecomgpt` repository | Cloud Run could not read the image `chat:v2` | yes | Read-only and on one repository |
| 5 | Have me grant `projectIamAdmin` | The three role bindings for `chat-tf-runner` failed with a 403 | yes, temporarily | The stack needs it, but only during the apply |
| 6 | `terraform apply`, the 5 remaining resources | To finish the stack after the two grants | yes | Same resources as the first plan. A first retry started before I had granted the roles and failed with the same 403s, the next one completed |
| 7 | `terraform apply` to set `OPENBLAS_NUM_THREADS=1` | `/chat` took 42 s and the load test would have failed | yes | Small, reversible and free. `/chat` went down to about 21 s |
| 8 | `terraform apply` to switch the service to gen2 | It expected NumPy to run faster there | yes | Same reasons, but it did not help: about 23 s |
| 9 | Load test with 8 clients for 300 s | With 20 clients for 120 s, 54% of the requests failed | yes | It is a load that 3 CPUs can hold, and I declare the change in the post-mortem |
| 10 | Optimise `infer.py` and rebuild the image (offered as the alternative to row 9) | `x ** 3` took about 40% of the compute time in a local profile | no | It changes a file provided by the course, needs a new build and might not have been enough |
<!--/answer-->

**The refusal.** Pick one row where you said no. What would have happened if you had said yes?
(~40 words)

<!--answer:refusal-->
Row 10, the change to `infer.py`. The agent would have edited a file provided by the course, and I would have had to build a new image. On my Mac the change cut the compute time by 37%, but 20 clients on 3 CPUs could still have failed. I would have replaced an image that works without being sure it solved the problem.
<!--/answer-->

**The 403.** At some point the agent tried something `agent-operator` was not allowed to do.
What was it, what did the error say, and what did the agent propose? You granted
`projectIamAdmin` — for how long, and did you revoke it afterwards? What could the agent have
done with it in that window that you would not have approved? (~70 words)

<!--answer:iam_403-->
Terraform could not give `chat-tf-runner` its roles: `Error 403: Policy update access denied`. The agent proposed that I grant `projectIamAdmin` just for the apply and then take it back. It held the role from 16:13:01 to 16:22:26, so 9 min 25 s for an apply of about 30 s.

Later I granted it again by mistake, by re-running old commands, and it stayed from 18:00:01 to 18:30:30. The agent noticed and asked me to remove it. No apply ran in that time, but with that role it could have made itself owner or removed other people's access.
<!--/answer-->

---

## 3. Judgement

**A claim you checked.** The agent tells you what it did — resources created, tests passed,
why a value is what it is. Pick one such claim, say how you verified it *independently* (the
diff, the plan, the console, a test you ran yourself), and what you found. If it turned out
wrong — a hallucinated attribute, a wrong diagnosis, a fix that made things worse, a summary
claiming work that was already in the scaffolding — quote the line and say how you caught it.
If it held up, say what would have had to be different for it not to. (~60 words)

<!--answer:claim_checked-->
The agent said that switching the service to gen2 should make `/chat` faster, because NumPy keeps allocating large arrays and gen1 makes that expensive. It sounded convincing, so I checked the Cloud Run request log myself, looking at single requests. Before the change they took 24.0 and 20.5 s, after it 26.6 and 22.7 s. The claim was wrong. The time goes into the model's own arithmetic, as a local profile showed later. If the claim had been right, `/chat` would have dropped to a few seconds.
<!--/answer-->

**Something you did by hand**, and why you did not delegate it. (~40 words)

<!--answer:by_hand-->
I granted and revoked the IAM roles myself, because an agent that can change permissions can also widen its own. `terraform destroy` stays with me too, since it can't be undone.
<!--/answer-->

**Trust.** After this phase: which parts of operating a stack would you hand to an agent
unsupervised, which with approval, and which never? One line each, with the reason. (~80 words)

<!--answer:trust_boundary-->
- **Unsupervised:** reading state, `plan`, `validate`, tests and logs. They change nothing, so stopping me for them only wastes time.
- **With approval:** `apply` and new versions of a service. I can go back, but I want to know what changes and what it costs. One of the agent's fixes sounded convincing and did nothing.
- **Never:** `destroy`, deletes and IAM changes. The first two can't be undone, and the third moves the boundary itself. After my own mistake with `projectIamAdmin`, I would also give powerful roles an expiry date.
<!--/answer-->
