"""Check every deployed policy of this project with IAM Access Analyzer (SPEC AC-2). Free, changes nothing.

Usage: AWS_PROFILE=fp python scripts/check_policies.py
"""

import json
import sys

import boto3

PREFIX = "fp-"
FORBIDDEN = {"ERROR", "SECURITY_WARNING"}

session = boto3.Session()
iam, s3, sqs, sns = (session.client(name) for name in ("iam", "s3", "sqs", "sns"))


def deployed_policies():
    """Yield (name, policy text, kind, resource type) for everything named fp-*."""
    for page in iam.get_paginator("list_roles").paginate():
        for role in page["Roles"]:
            name = role["RoleName"]
            if not name.startswith(PREFIX):
                continue
            trust = json.dumps(role["AssumeRolePolicyDocument"])
            yield f"trust of {name}", trust, "RESOURCE_POLICY", "AWS::IAM::AssumeRolePolicyDocument"
            for policy in iam.list_role_policies(RoleName=name)["PolicyNames"]:
                document = iam.get_role_policy(RoleName=name, PolicyName=policy)["PolicyDocument"]
                yield f"{name}/{policy}", json.dumps(document), "IDENTITY_POLICY", None
    for page in iam.get_paginator("list_policies").paginate(Scope="Local"):
        for policy in page["Policies"]:
            if policy["PolicyName"].startswith(PREFIX):
                version = iam.get_policy_version(
                    PolicyArn=policy["Arn"], VersionId=policy["DefaultVersionId"]
                )
                document = version["PolicyVersion"]["Document"]
                yield policy["PolicyName"], json.dumps(document), "IDENTITY_POLICY", None
    for bucket in s3.list_buckets()["Buckets"]:
        if bucket["Name"].startswith(PREFIX):
            text = s3.get_bucket_policy(Bucket=bucket["Name"])["Policy"]
            yield f"bucket {bucket['Name']}", text, "RESOURCE_POLICY", "AWS::S3::Bucket"
    for url in sqs.list_queues(QueueNamePrefix=PREFIX).get("QueueUrls", []):
        text = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["Policy"])["Attributes"]["Policy"]
        yield f"queue {url.rsplit('/', 1)[1]}", text, "RESOURCE_POLICY", None
    for topic in sns.list_topics()["Topics"]:
        name = topic["TopicArn"].rsplit(":", 1)[1]
        if name.startswith(PREFIX):
            text = sns.get_topic_attributes(TopicArn=topic["TopicArn"])["Attributes"]["Policy"]
            yield f"topic {name}", text, "RESOURCE_POLICY", None


def main() -> int:
    analyzer = session.client("accessanalyzer")
    all_ok = True
    for name, text, kind, resource_type in deployed_policies():
        extra = {"validatePolicyResourceType": resource_type} if resource_type else {}
        pages = analyzer.get_paginator("validate_policy").paginate(
            policyDocument=text, policyType=kind, **extra
        )
        findings = [finding for page in pages for finding in page["findings"]]
        ok = not any(finding["findingType"] in FORBIDDEN for finding in findings)
        all_ok = all_ok and ok
        print(f"{'PASS' if ok else 'FAIL'}  {name}")
        for finding in findings:
            print(f"      {finding['findingType']} {finding['issueCode']}: {finding['findingDetails']}")
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
