import { AnnotationWorkspace } from '@/apps/web/workspace/AnnotationViews';
export default async function AnnotationTaskPage({ params }: { params: Promise<{ id: string }> }) { const { id } = await params; return <AnnotationWorkspace taskId={id} />; }
