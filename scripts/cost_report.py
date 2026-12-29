"""Show what this AWS account really costs (SPEC section 4). Free: it does not use the paid Cost Explorer API.

Usage: AWS_PROFILE=fp python scripts/cost_report.py
"""

import boto3

session = boto3.Session()


def main() -> None:
    account = session.client("sts").get_caller_identity()["Account"]

    plan = session.client("freetier", region_name="us-east-1").get_account_plan_state()
    credits_left = plan.get("accountPlanRemainingCredits", {})
    print(f"Plan: {plan['accountPlanType']}, ends {plan.get('accountPlanExpirationDate', 'never')}")
    print(f"Credits left: {credits_left.get('amount', 0)} {credits_left.get('unit', '')}")

    budget = session.client("budgets").describe_budget(AccountId=account, BudgetName="fp-monthly")["Budget"]
    spent = budget.get("CalculatedSpend", {}).get("ActualSpend", {}).get("Amount", "not known yet")
    limit = budget["BudgetLimit"]
    print(f"This month before credits: {spent} of {limit['Amount']} {limit['Unit']}")

    print("Free amounts used this month:")
    pages = session.client("freetier", region_name="us-east-1").get_paginator("get_free_tier_usage")
    for page in pages.paginate():
        for usage in page["freeTierUsages"]:
            used, allowed = usage["actualUsageAmount"], usage["limit"]
            print(f"  {usage['service']}, {usage['usageType']}: {used:g} of {allowed:g} {usage['unit']}")


if __name__ == "__main__":
    main()
