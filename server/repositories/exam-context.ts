import type { SupabaseClient } from '@supabase/supabase-js'

export async function hasOwnedExamContext(
  supabase: SupabaseClient,
  ownerId: string,
  examContextId: string,
  examId: string,
) {
  const { data, error } = await supabase
    .from('user_exam_contexts')
    .select('id')
    .eq('id', examContextId)
    .eq('owner_id', ownerId)
    .eq('exam_id', examId)
    .maybeSingle()
  return { exists: Boolean(data), error }
}
