import { WorkOrdersListView } from '@/apps/web/workspace/RecruitmentViews';
export default async function WorkOrdersPage({searchParams}:{searchParams:Promise<{as?:string}>}){const {as}=await searchParams;return <WorkOrdersListView persona={as==='vendor'?'vendor':'freelancer'}/>;}
