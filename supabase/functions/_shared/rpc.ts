// rpc.ts
// The slice of the Supabase client the functions use to call the database, so tests can pass a stub.

export interface RpcClient {
  rpc(
    fn: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { code?: string; message: string } | null }>;
}
