# Customer journey

| Step | Actor | Action and durable evidence |
| ---: | --- | --- |
| 1 | Visitor | Views the website, service pricing, and process. |
| 2 | Visitor | Submits free preliminary screening. Receipt identifies the submission and explains manual review. |
| 3 | System | Routes a new request into the staff queue and creates a minimal in-app notification. |
| 4 | Admin | Reviews the answers and records a review separately. |
| 5 | Admin | Contacts the customer to clarify next steps. R2 adds a durable communication history. |
| 6 | Admin | Creates a housing assistance case from the request and records responsibility. |
| 7 | Admin | Identifies and verifies a potential rental opportunity. |
| 8 | Admin | Prepares and publishes a priced service quotation tied to the verified match. |
| 9 | Customer | Reviews and accepts the service terms from the private portal. |
| 10 | System | Generates the invoice atomically with acceptance. |
| 11 | Customer | Pays the agreed service fee through approved instructions or an enabled provider. |
| 12 | Finance or provider | Verifies payment and reconciles the invoice. |
| 13 | System | Exposes authorized next steps when settlement qualifies. R1 shows status and instructions. R2 enables application progression. |
| 14 | Customer | Completes approved information and verification through authorized channels. |
| 15 | Admin | Provides truthful rental application assistance. |
| 16 | Landlord | Makes the rental decision. Staff record the source and update the case. |
| 17 | Admin | Completes or closes the case and starts the applicable retention process. |

In Express, staff record availability of the housing assistance service and confirm the screening-based catalog price. The approved offer policy and approved billing and refund terms let staff publish a catalog offer and continue to the case-linked invitation. The customer reviews the current offer and accepts its terms before payment. An issued price revision replaces the previous offer and requires fresh acceptance. The screening's monthly rental budget is recorded separately from the assistance fee. A verified rental opportunity still governs the property-linked workflow.

A customer can withdraw, an opportunity can become unavailable, and a payment can require reconciliation. See [pre-screening](PRE-SCREENING.md), [case management](CASE-MANAGEMENT.md), [payments](QUOTATIONS-AND-PAYMENTS.md), and [rental applications](RENTAL-APPLICATIONS.md).
