import type { AppleTransaction } from "./policy.ts";
export interface VerifiedNotification {
  id: string;
  type: string;
  environment: string;
  transaction: AppleTransaction | null;
}
export interface PurchaseVerifier {
  transaction(jws: string): Promise<AppleTransaction>;
  notification(jws: string): Promise<VerifiedNotification>;
}
