import { WorkOrderDetailView } from '@/apps/web/workspace/RecruitmentViews';
export default async function WorkOrderPage({params}:{params:Promise<{id:string}>}){const {id}=await params;return <WorkOrderDetailView workOrderId={id}/>;}
