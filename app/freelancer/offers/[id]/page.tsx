import { OfferDetailView } from '@/apps/web/workspace/RecruitmentViews';
export default async function FreelancerOfferPage({params}:{params:Promise<{id:string}>}){const {id}=await params;return <OfferDetailView offerId={id}/>;}
